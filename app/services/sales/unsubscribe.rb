# frozen_string_literal: true

module Sales
  # The link at the foot of every sales email. It carries the address
  # itself, signed, so it works for good, whatever becomes of the lead.
  module Unsubscribe
    PURPOSE = :sales_unsubscribe

    module_function

    def token(email) = email.present? ? verifier.generate(email.to_s.strip.downcase, purpose: PURPOSE) : "preview"
    def email(token) = verifier.verified(token, purpose: PURPOSE)
    def verifier = ActiveSupport::MessageVerifier.new(Rails.application.key_generator.generate_key("sales unsubscribe"), url_safe: true, digest: "SHA256")
  end
end
