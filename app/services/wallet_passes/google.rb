# frozen_string_literal: true

# Both arrive with the rpush gem; list them in the Gemfile if that ever goes.
require "googleauth"
require "jwt"

module WalletPasses
  # Google Wallet, over its REST API, signed in as CocoScout's service
  # account (the way FcmClient is). One event ticket class per date (the
  # show, its venue and times, the organization's logo and colors) and one
  # object per ticket (its QR code, seat, holder, type, and state). Settings
  # come from the environment (or Rails credentials under wallet:):
  #
  #   GOOGLE_WALLET_ISSUER_ID             the issuer ID from Google's Pay & Wallet Console
  #   GOOGLE_WALLET_SERVICE_ACCOUNT_JSON  the service account's key file, as is
  #                                       or base64-encoded onto one line
  #
  # Without both no Google button is drawn and nothing is sent.
  module Google
    HOST = "walletobjects.googleapis.com"
    BASE = "/walletobjects/v1"
    SCOPE = "https://www.googleapis.com/auth/wallet_object.issuer"
    SAVE = "https://pay.google.com/gp/v/save/"
    STATES = { active: "ACTIVE", used: "COMPLETED", inactive: "INACTIVE" }.freeze

    class Error < StandardError; end

    Response = Data.define(:status, :body) do
      def ok? = status.between?(200, 299)
      def exists? = status == 409
      def missing? = status == 404
    end

    @lock = Mutex.new

    module_function

    def configured? = WalletPasses.setting("GOOGLE_WALLET_ISSUER_ID").present? && WalletPasses.setting("GOOGLE_WALLET_SERVICE_ACCOUNT_JSON").present?

    def issuer_id = WalletPasses.setting("GOOGLE_WALLET_ISSUER_ID").to_s.strip

    def service_account
      raw = WalletPasses.setting("GOOGLE_WALLET_SERVICE_ACCOUNT_JSON").to_s.strip
      JSON.parse(raw.start_with?("{") ? raw : Base64.decode64(raw))
    end

    # Ids are ours to choose, under the issuer. Anything but production
    # marks its own, so a development copy never touches a real pass.
    def prefix = Rails.env.production? ? "" : "#{Rails.env}-"

    def class_id(listing) = "#{issuer_id}.#{prefix}date-#{listing.id}"

    def object_id_for(pass) = "#{issuer_id}.#{prefix}ticket-#{pass.serial}"

    # "Save to Google Wallet" for these passes, one link for all of them.
    # Google is given the date and each ticket first, so the link only has
    # to name them, and what is saved can be changed later.
    def save_url(passes)
      passes = Array(passes)
      passes.map { |pass| pass.ticket.ticket_listing }.uniq.each { |listing| put_class(listing) }
      passes.each { |pass| put_object(pass) }
      WalletPass.where(id: passes.map(&:id), google_saved_at: nil).update_all(google_saved_at: Time.current)
      SAVE + save_token(passes)
    end

    # The link's signed part: who we are, and the tickets to save.
    def save_token(passes)
      account = service_account
      claims = { iss: account.fetch("client_email"), aud: "google", typ: "savetowallet", iat: Time.current.to_i, origins: [],
                 payload: { eventTicketObjects: Array(passes).map { |pass| { id: object_id_for(pass) } } } }
      JWT.encode(claims, OpenSSL::PKey::RSA.new(account.fetch("private_key")), "RS256")
    end

    # The ticket as it is now. A ticket Google was never given is left alone.
    def update_object(pass)
      response = request(:patch, "/eventTicketObject/#{object_id_for(pass)}", object_json(pass).except(:id, :classId))
      raise Error, "Google Wallet object #{response.status}: #{response.body.to_s.first(300)}" unless response.ok? || response.missing?

      response
    end

    # The date as it is now, with a message to every phone holding a ticket
    # for it when it moved or was canceled (Google allows three a day).
    def update_class(listing, notice: nil)
      response = request(:patch, "/eventTicketClass/#{class_id(listing)}", class_json(listing).except(:id))
      return response if response.missing?
      raise Error, "Google Wallet class #{response.status}: #{response.body.to_s.first(300)}" unless response.ok?

      message = notice_message(listing, notice)
      request(:post, "/eventTicketClass/#{class_id(listing)}/addMessage", { message: message }) if message
      response
    end

    def put_class(listing)
      response = request(:post, "/eventTicketClass", class_json(listing))
      response = request(:patch, "/eventTicketClass/#{class_id(listing)}", class_json(listing).except(:id)) if response.exists?
      raise Error, "Google Wallet class #{response.status}: #{response.body.to_s.first(300)}" unless response.ok?
    end

    def put_object(pass)
      response = request(:post, "/eventTicketObject", object_json(pass))
      response = request(:patch, "/eventTicketObject/#{object_id_for(pass)}", object_json(pass).except(:id, :classId)) if response.exists?
      raise Error, "Google Wallet object #{response.status}: #{response.body.to_s.first(300)}" unless response.ok?
    end

    def class_json(listing)
      show = listing.show
      organization = listing.organization
      zone = ActiveSupport::TimeZone[organization.time_zone.presence || TimeZones.default]
      colors = PageColors.for(TicketingProfile.for(organization), listing.production_ticketing, listing)
      body = {
        id: class_id(listing),
        issuerName: organization.name,
        reviewStatus: "UNDER_REVIEW",
        eventName: words(listing.display_title),
        dateTime: { start: show.date_and_time.in_time_zone(zone).iso8601,
                    end: (listing.ends_at || (show.date_and_time + 2.hours)).in_time_zone(zone).iso8601 },
        hexBackgroundColor: colors.background
      }
      if show.location
        place = [ show.location.name, show.room_name ].compact.uniq.join(" · ")
        body[:venue] = { name: words(place), address: words(show.location.full_address.presence || show.location.name) }
      end
      logo = picture_url(organization.logo.attached? ? organization.logo : nil, [ 660, 660 ])
      body[:logo] = { sourceUri: { uri: logo } } if logo
      hero = picture_url(show.ticket_page_image&.attachment, [ 1032, 1032 ])
      body[:heroImage] = { sourceUri: { uri: hero } } if hero
      body
    end

    def object_json(pass)
      facts = Facts.new(pass.ticket, pass: pass)
      body = {
        id: object_id_for(pass),
        classId: class_id(facts.listing),
        state: STATES.fetch(facts.state),
        barcode: { type: "QR_CODE", value: facts.code_url },
        ticketNumber: facts.ticket.code,
        ticketType: words(facts.type),
        reservationInfo: { confirmationCode: facts.order.code },
        linksModuleData: { uris: [ { uri: facts.order_url, description: "Your tickets" } ] }
      }
      body[:ticketHolderName] = facts.holder if facts.holder
      body[:seatInfo] = { seat: words(facts.seat) } if facts.seat
      body
    end

    # What a phone is shown when the date changes; nil when it isn't news.
    def notice_message(listing, notice)
      show = listing.show
      title = listing.display_title
      zone = ActiveSupport::TimeZone[listing.organization.time_zone.presence || TimeZones.default]
      starts = show.date_and_time.in_time_zone(zone)
      case notice.to_s
      when "canceled"
        return nil unless show.canceled

        { header: "This show was canceled", body: "#{title} on #{starts.strftime('%A, %B %-d')} was canceled.", messageType: "TEXT_AND_NOTIFY" }
      when "moved"
        return nil if show.canceled

        place = [ show.location&.name, show.room_name ].compact.uniq.join(", ")
        where = place.present? ? " at #{place}" : ""
        { header: "This show changed", body: "#{title} is now #{starts.strftime('%A, %B %-d at %-l:%M %p')}#{where}.", messageType: "TEXT_AND_NOTIFY" }
      end
    end

    def words(text) = { defaultValue: { language: "en-US", value: text.to_s } }

    # Google fetches pictures itself, so only an address the public can
    # reach is any use (production's).
    def picture_url(attachment, size)
      return nil unless attachment&.attached?

      options = Rails.application.config.action_mailer.default_url_options || {}
      return nil unless options[:protocol].to_s == "https"

      Rails.application.routes.url_helpers.rails_representation_url(attachment.variant(resize_to_limit: size, format: :png), **options)
    rescue StandardError
      nil
    end

    # Google's access token lasts an hour; shared until it's five minutes
    # from running out.
    def access_token
      @lock.synchronize do
        @credentials ||= ::Google::Auth::ServiceAccountCredentials.make_creds(
          json_key_io: StringIO.new(service_account.to_json), scope: SCOPE
        )
        @credentials.fetch_access_token! if @credentials.access_token.nil? || @credentials.expires_within?(300)
        @credentials.access_token
      end
    end

    def request(verb, path, body)
      klass = { post: Net::HTTP::Post, patch: Net::HTTP::Patch }.fetch(verb)
      message = klass.new(BASE + path, "Authorization" => "Bearer #{access_token}", "Content-Type" => "application/json")
      message.body = body.to_json
      response = Net::HTTP.start(HOST, 443, use_ssl: true, open_timeout: 5, read_timeout: 10) { |http| http.request(message) }
      Response.new(status: response.code.to_i, body: response.body)
    end
  end
end
