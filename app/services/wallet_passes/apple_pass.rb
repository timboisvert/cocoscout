# frozen_string_literal: true

module WalletPasses
  # One ticket as an Apple Wallet pass (.pkpass): an event ticket with the
  # ticket's QR code, built by hand as Apple's Wallet guide describes. The
  # files (pass.json and the pictures), a manifest of each one's SHA-1, and
  # the manifest signed with the Pass Type ID certificate, zipped.
  #
  #   WalletPasses::ApplePass.new(pass).to_pkpass
  #   WalletPasses::ApplePass.bundle(passes)   # an order's, as one .pkpasses
  class ApplePass
    ICONS = Rails.root.join("lib/wallet/apple")
    PKPASS = "application/vnd.apple.pkpass"
    PKPASSES = "application/vnd.apple.pkpasses"

    attr_reader :pass, :facts

    def self.bundle(passes)
      zipped(passes.each_with_index.to_h { |pass, index| [ "ticket-#{index + 1}.pkpass", new(pass).to_pkpass ] })
    end

    def self.zipped(files)
      Zip::OutputStream.write_buffer do |zip|
        files.each do |name, bytes|
          zip.put_next_entry(name)
          zip.write(bytes)
        end
      end.string
    end

    def initialize(pass)
      @pass = pass
      @facts = Facts.new(pass.ticket, pass: pass)
    end

    def to_pkpass
      contents = files
      manifest = contents.transform_values { |bytes| Digest::SHA1.hexdigest(bytes) }.to_json
      self.class.zipped(contents.merge("manifest.json" => manifest, "signature" => signature(manifest)))
    end

    # Everything in the pass but the manifest and the signature.
    def files
      @files ||= { "pass.json" => json.to_json }.merge(icons).merge(pictures)
    end

    def json
      colors = facts.colors
      body = {
        formatVersion: 1,
        passTypeIdentifier: Apple.pass_type_id,
        teamIdentifier: Apple.team_id,
        serialNumber: pass.serial,
        organizationName: facts.organization.name,
        description: "Ticket for #{facts.title}",
        foregroundColor: rgb(colors.heading),
        labelColor: rgb(colors.text),
        backgroundColor: rgb(colors.background),
        barcodes: [ { format: "PKBarcodeFormatQR", message: facts.code_url, messageEncoding: "iso-8859-1" } ],
        relevantDate: facts.starts_at.iso8601,
        semantics: semantics,
        eventTicket: fields
      }
      body[:logoText] = facts.organization.name unless pictures.key?("logo@2x.png")
      body[:voided] = true unless facts.active?
      # Apple only calls a web service over HTTPS: production has one, a
      # development copy doesn't, and its passes just never update.
      service = web_service_url
      body.merge!(webServiceURL: service, authenticationToken: pass.auth_token) if service
      body
    end

    private

    # What the pass shows. A field with a changeMessage is what the lock
    # screen says when it changes ("Now Friday, January 8, 8:00 PM").
    def fields
      auxiliary = []
      auxiliary << { key: "seat", label: "Seat", value: facts.seat, changeMessage: "Your seat is now %@" } if facts.seat
      auxiliary << { key: "type", label: "Ticket", value: facts.type }
      auxiliary << { key: "holder", label: "Name", value: facts.holder } if facts.holder
      auxiliary << { key: "status", label: "Status", value: "Checked in" } if facts.state == :used

      back = [ { key: "order", label: "Order", value: facts.order.code },
               { key: "tickets", label: "Your tickets", value: facts.order_url } ]
      back.unshift({ key: "address", label: "Address", value: facts.address }) if facts.address
      back.unshift({ key: "notice", label: "About this ticket", value: facts.inactive_words, changeMessage: "%@" }) unless facts.active?

      {
        primaryFields: [ { key: "event", label: facts.organization.name, value: facts.title } ],
        secondaryFields: [
          { key: "when", label: "When", value: facts.starts_at.iso8601, dateStyle: "PKDateStyleMedium", timeStyle: "PKDateStyleShort",
            ignoresTimeZone: true, changeMessage: "Now %@" },
          ({ key: "where", label: "Where", value: facts.place, changeMessage: "Now at %@" } if facts.place)
        ].compact,
        auxiliaryFields: auxiliary,
        backFields: back
      }
    end

    # Apple's own event fields: they cost nothing, and Wallet and Siri read them.
    def semantics
      {
        eventType: "PKEventTypeLivePerformance",
        eventName: facts.title,
        eventStartDate: facts.starts_at.iso8601,
        eventEndDate: facts.ends_at.iso8601,
        venueName: facts.venue,
        venueRoom: facts.room,
        seats: (facts.seat ? [ { seatDescription: facts.seat } ] : nil),
        attendeeName: facts.holder
      }.compact
    end

    def icons
      %w[icon.png icon@2x.png icon@3x.png].index_with { |name| ICONS.join(name).binread }
    end

    # The organization's logo and the show's poster, when they can be drawn
    # as PNGs. A pass without them is still a good pass.
    def pictures
      @pictures ||= {
        "logo@2x.png" => png(facts.logo, [ 320, 100 ]),
        "thumbnail@2x.png" => png(facts.poster, [ 180, 180 ])
      }.compact
    end

    def png(attachment, size)
      return nil unless attachment&.attached?

      attachment.variant(resize_to_limit: size, format: :png).processed.download
    rescue StandardError => e
      Rails.logger.warn("WalletPasses::ApplePass picture skipped: #{e.class}: #{e.message}")
      nil
    end

    def signature(manifest)
      flags = OpenSSL::PKCS7::DETACHED | OpenSSL::PKCS7::BINARY
      OpenSSL::PKCS7.sign(Apple.certificate, Apple.key, manifest, [ Apple.wwdr ], flags).to_der
    end

    def web_service_url
      url = Rails.application.routes.url_helpers.apple_wallet_service_url(**(Rails.application.config.action_mailer.default_url_options || {}))
      url.start_with?("https://") ? url : nil
    rescue StandardError
      nil
    end

    def rgb(hex)
      red, green, blue = hex.delete("#").scan(/../).map { |pair| pair.to_i(16) }
      "rgb(#{red}, #{green}, #{blue})"
    end
  end
end
