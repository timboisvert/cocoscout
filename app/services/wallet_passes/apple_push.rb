# frozen_string_literal: true

# Arrives with the rpush gem; list it in the Gemfile if that ever goes.
require "net-http2"

module WalletPasses
  # Telling an iPhone that a pass it holds changed: an empty notice over
  # Apple's push service, signed in with the Pass Type ID certificate (not
  # the app's key, which ApnsClient uses) and addressed to the pass type.
  # The phone then asks our web service for the new pass. Pass notices always
  # go through Apple's production service, whatever the build.
  #
  #   WalletPasses::ApplePush.open { |push| push.deliver(push_token) }
  class ApplePush
    HOST = "https://api.push.apple.com"

    Result = Data.define(:status, :reason) do
      def ok? = status == 200

      # The pass was removed from that phone: forget the registration.
      def gone? = status == 410 || %w[BadDeviceToken Unregistered DeviceTokenNotForTopic].include?(reason)
    end

    def self.open
      push = new
      yield push
    ensure
      push&.close
    end

    def deliver(push_token)
      response = connection.call(:post, "/3/device/#{push_token}", body: "{}",
                                 headers: { "apns-topic" => Apple.pass_type_id }, timeout: 10)
      return Result.new(status: 0, reason: "NoAnswer") unless response

      Result.new(status: response.status.to_i, reason: reason_in(response.body))
    end

    def close
      @connection&.close
    end

    private

    def connection
      @connection ||= NetHttp2::Client.new(HOST, ssl_context: ssl_context, connect_timeout: 5)
    end

    def ssl_context
      context = OpenSSL::SSL::SSLContext.new
      context.cert = Apple.certificate
      context.key = Apple.key
      context.extra_chain_cert = [ Apple.wwdr ]
      context
    end

    def reason_in(body)
      body.present? ? JSON.parse(body)["reason"] : nil
    rescue JSON::ParserError
      nil
    end
  end
end
