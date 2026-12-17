# frozen_string_literal: true

module Sales
  # A rep's own inbox, through Google's sign-in: CocoScout sends their
  # approved emails from it, and reads it for replies and bounces. Nobody
  # cuts and pastes (Tim, 2026-12-16). Set SALES_GOOGLE_CLIENT_ID and
  # SALES_GOOGLE_CLIENT_SECRET: an app internal to the sales Workspace
  # account, a project of its own and not the calendar's.
  class GmailApi
    Error = GoogleCalendarApi::Error
    Unauthorized = GoogleCalendarApi::Unauthorized
    RateLimited = GoogleCalendarApi::RateLimited

    SEND = "https://www.googleapis.com/auth/gmail.send"
    READ = "https://www.googleapis.com/auth/gmail.readonly"
    SCOPES = [ "openid", "email", SEND, READ ].freeze
    HOST = "gmail.googleapis.com"

    class << self
      def configured? = client_id.present? && client_secret.present?
      def client_id = ENV["SALES_GOOGLE_CLIENT_ID"].presence
      def client_secret = ENV["SALES_GOOGLE_CLIENT_SECRET"].presence

      def authorize_url(state:, redirect_uri:, hint: nil)
        "https://#{GoogleCalendarApi::AUTH_HOST}/o/oauth2/v2/auth?" + {
          client_id: client_id, redirect_uri: redirect_uri, response_type: "code", scope: SCOPES.join(" "), access_type: "offline", prompt: "consent",
          state: state, login_hint: hint
        }.compact.to_query
      end

      # => { "access_token", "refresh_token", "expires_at", "email" }
      def exchange_code(code, redirect_uri:)
        body = token_request(code: code, redirect_uri: redirect_uri, grant_type: "authorization_code")
        granted = body["scope"].to_s.split
        raise Error, "Google did not give CocoScout permission to send and read this inbox. Connect again and leave both boxes ticked." unless [ SEND, READ ].all? { |scope| granted.include?(scope) }

        tokens(body).merge("refresh_token" => body["refresh_token"], "email" => email_in(body["id_token"])).compact
      end

      def refresh(refresh_token) = tokens(token_request(refresh_token: refresh_token, grant_type: "refresh_token"))

      def revoke(token)
        request = Net::HTTP::Post.new("/revoke")
        request.set_form_data(token: token)
        GoogleCalendarApi.perform(GoogleCalendarApi::TOKEN_HOST, request)
      end

      # The API for a rep's inbox, with a token that still has a few minutes.
      def for(rep)
        saved = rep.inbox_tokens
        if saved["expires_at"].blank? || Time.zone.parse(saved["expires_at"]) < 2.minutes.from_now
          saved = saved.merge(refresh(saved["refresh_token"]))
          rep.inbox_tokens = saved
          rep.save!
        end
        new(saved["access_token"])
      end

      private

      def token_request(form)
        request = Net::HTTP::Post.new("/token")
        request.set_form_data(form.merge(client_id: client_id, client_secret: client_secret))
        GoogleCalendarApi.perform(GoogleCalendarApi::TOKEN_HOST, request)
      end

      def tokens(body) = { "access_token" => body["access_token"], "expires_at" => body["expires_in"].to_i.seconds.from_now.iso8601 }

      # From the id token Google sent us directly, so it's read as it is.
      def email_in(id_token)
        payload = id_token.to_s.split(".")[1].to_s
        JSON.parse(Base64.urlsafe_decode64(payload + ("=" * (-payload.size % 4))))["email"].to_s.downcase.presence
      rescue ArgumentError, JSON::ParserError
        nil
      end
    end

    def initialize(access_token)
      @access_token = access_token
    end

    # => { "id", "threadId" }
    def send_message(raw, thread_id: nil)
      request = Net::HTTP::Post.new("/gmail/v1/users/me/messages/send", headers)
      request.body = { raw: Base64.urlsafe_encode64(raw), threadId: thread_id }.compact.to_json
      GoogleCalendarApi.perform(HOST, request)
    end

    # The ids of what matches, newest first: [{ "id", "threadId" }, ...]
    def list(query, most: 200)
      found = []
      token = nil
      loop do
        page = get("messages?#{{ q: query, maxResults: 100, includeSpamTrash: true, pageToken: token }.compact.to_query}")
        found.concat(Array(page["messages"]))
        token = page["nextPageToken"]
        break if token.nil? || found.size >= most
      end
      found.first(most)
    end

    # Who a message is from and what thread it's in, without its words.
    def headers_of(id) = get("messages/#{ERB::Util.url_encode(id)}?format=metadata")

    # The id of the message that began a thread.
    def first_in_thread(id) = get("threads/#{ERB::Util.url_encode(id)}?format=minimal")["messages"].to_a.first&.fetch("id")

    def message(id)
      found = get("messages/#{ERB::Util.url_encode(id)}?format=raw")
      found.merge("mail" => Mail.read_from_string(Base64.urlsafe_decode64(found["raw"].to_s)))
    end

    private

    def get(path) = GoogleCalendarApi.perform(HOST, Net::HTTP::Get.new("/gmail/v1/users/me/#{path}", headers))
    def headers = { "Authorization" => "Bearer #{@access_token}", "Content-Type" => "application/json" }
  end
end
