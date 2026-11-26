# frozen_string_literal: true

module Webhooks
  # How a receiving server checks a delivery came from CocoScout: the
  # CocoScout-Signature header is "t=<unix time>,v1=<hex>", where v1 is
  # HMAC-SHA256 of "<t>.<raw body>" with the endpoint's secret. Reject a
  # timestamp more than five minutes old.
  module Signature
    module_function

    def header(secret, body, at: Time.current)
      t = at.to_i
      "t=#{t},v1=#{OpenSSL::HMAC.hexdigest('SHA256', secret, "#{t}.#{body}")}"
    end
  end
end
