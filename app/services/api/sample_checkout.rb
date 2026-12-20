# frozen_string_literal: true

module Api
  # A test key's checkout link (Tim's plan, 2026-12-09). A test key's writes
  # are undone, so the order behind its checkout is never saved and the real
  # checkout page has nothing to open. Its link goes to a sample checkout
  # page instead, which needs no order: the link itself carries which date
  # and which tickets, signed, and the page prices them the way the real
  # checkout does, holding nothing and charging nothing
  # (TicketSampleCheckoutsController).
  module SampleCheckout
    module_function

    PURPOSE = "api-sample-checkout"
    LASTS = 1.day

    # quantities: { ticket_type_id => how many }; amount: a Pay what you
    # can ticket's chosen amount (nil prices it at the minimum).
    def token(listing, quantities, code = nil, amount = nil)
      verifier.generate({ "l" => listing.id, "q" => quantities.to_h { |id, count| [ id.to_s, count.to_i ] }, "c" => code.presence, "a" => amount },
                        expires_in: LASTS, purpose: PURPOSE)
    end

    # What a link carries, or nil when it isn't one of ours or has run out.
    def read(token)
      data = verifier.verified(token.to_s, purpose: PURPOSE)
      data.is_a?(Hash) ? data : nil
    end

    def url(listing, quantities, code = nil, amount = nil)
      Api::Presenters.url(:tickets_sample_checkout_url, token: token(listing, quantities, code, amount))
    end

    def verifier
      @verifier ||= ActiveSupport::MessageVerifier.new(Rails.application.key_generator.generate_key(PURPOSE), url_safe: true, serializer: JSON)
    end
  end
end
