# frozen_string_literal: true

module Api
  # A sale paid for outside CocoScout (another register, another box office)
  # recorded through the API: POST /v1/orders with paid: "elsewhere".
  #
  # The tickets are real (QR codes, the buyer's email when asked for, the
  # door scans them) and take seats like any other. No money moves through
  # CocoScout, so there are no card fees and nothing posts to the CocoScout
  # balance or the books: channel "elsewhere", money_path "external". The
  # CocoScout line in Show Financials doesn't count them (TicketSalesSync
  # counts money_path cocoscout and cash); the organization records that
  # money where it landed.
  class ElsewhereSale
    # amount_cents: what each Pay what you can ticket was sold for; required
    # when the date is priced that way, and checked against its minimum.
    def self.record!(listing:, quantities:, buyer_name:, buyer_email:, api_key:, note: nil, email_tickets: true, amount_cents: nil)
      raise TicketCheckout::Error, "This show was canceled." if listing.status == "canceled" || listing.show.canceled

      tiers = listing.ticket_tiers.active.index_by(&:id)
      requests = quantities.to_h.filter_map do |tier_id, count|
        tier = tiers[tier_id.to_i]
        raise TicketCheckout::Error, "Ticket type #{tier_id} isn't on this show." unless tier

        count = count.to_i
        [ tier, count ] if count.positive?
      end.to_h
      raise TicketCheckout::Error, "Choose at least one ticket." if requests.empty?

      if requests.keys.any?(&:pay_what_you_can?)
        raise TicketCheckout::Error, "A Pay what you can ticket needs price_cents: what the buyer paid for each ticket." if amount_cents.nil?

        error = PricingOptions.for(listing).amount_error(amount_cents, any_amount: true)
        raise TicketCheckout::Error, error if error
      end

      order = nil
      Ticketing::Inventory.reserve!(listing, TicketCheckout.seat_requests(requests)) do
        order = TicketOrder.create!(organization: listing.organization, ticket_listing: listing, status: "paid", paid_at: Time.current,
                                    channel: "elsewhere", money_path: "external", fee_mode: listing.effective_fee_mode,
                                    buyer_name: buyer_name.to_s.squish.presence, buyer_email: buyer_email.to_s.strip.downcase.presence,
                                    note: note.to_s.squish.truncate(500).presence, api_key: api_key,
                                    pwyc_amount_cents: (amount_cents if requests.keys.any?(&:pay_what_you_can?)))
        requests.each do |tier, count|
          count.times do
            (tier.pay_what_you_can? ? [ amount_cents ] : tier.seat_prices).each do |cents|
              order.tickets.create!(ticket_tier: tier.base_tier, bundle_tier: (tier if tier.bundle?), ticket_listing: listing,
                                    status: "valid", price_cents: cents, discount_cents: 0)
            end
          end
        end
        TicketCheckout.price!(order)
      end
      TicketOrderConfirmationJob.perform_later(order.id) if email_tickets && order.buyer_email.present?
      TicketingAfterSaleJob.perform_later(order.id)
      order
    rescue Ticketing::Inventory::SoldOut
      raise TicketCheckout::Error, "That's more than the seats left for this show."
    end
  end
end
