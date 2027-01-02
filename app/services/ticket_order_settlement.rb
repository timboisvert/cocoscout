# frozen_string_literal: true

# A ticket order's money arrived. Idempotent — the webhook and the buyer's
# return from Stripe both call it, and only the first one does anything:
#   - the held tickets become real;
#   - the theater's CocoScout balance gets what it nets (OrgCashEntry);
#   - the books record the sale (LedgerPosting): the ticket money waits in
#     "Tickets sold for upcoming shows" until the show happens, tax goes to
#     "Tax to pay the government", fees net against buyer-paid fees;
#   - the show's financials get their CocoScout Tickets row;
#   - the buyer gets their tickets by email.
#
# Money that arrives after the hold ran out still counts if the seats are
# still there; if they've gone, the buyer is refunded.
class TicketOrderSettlement
  class SeatsGone < StandardError; end

  # seats_checked: a purchase already made sure every order's seats are still
  # there (TicketPurchaseSettlement), so a late payment never splits it.
  # confirm: false when a purchase sends one email for all its shows.
  # amount_cents: what the card paid, when a PaymentIntent did. It must be the
  # order's total — the checkout page can add products after the intent is
  # made, and paying the older, smaller intent mustn't get them free. A
  # payment for anything else is refunded and the order canceled.
  # paid_over_time: the last payment of a season or pass paid over time
  # (Ticketing::SeatPayments): the money arrived with each payment and the
  # sales tax was set aside with the first, so neither is recorded again.
  def self.settle!(order, payment_intent_id: nil, charge_id: nil, seats_checked: false, confirm: true, amount_cents: nil, paid_over_time: false)
    settled = false
    wrong_amount = false
    order.with_lock do
      next if order.paid? || %w[refunded canceled exchanged].include?(order.status)

      if amount_cents && amount_cents != order.card_cents
        wrong_amount = true
        next
      end

      late = order.hold_expired? || order.status == "expired"
      ensure_seats_still_free!(order) if !seats_checked && late
      # A late payment's tickets may have let go of their seats when the
      # checkout ended (Ticketing::Inventory.void_stale_holds!): the seats
      # are still free, so the tickets come back.
      order.tickets.where(status: "void").update_all(status: "reserved", updated_at: Time.current) if late
      # A gift certificate's held money is spent for good (its checkout does
      # this for every order in it; an order on its own does it here).
      redeem_gift!(order) unless order.ticket_purchase
      order.told_current_show!
      order.update!(status: "paid", paid_at: Time.current, expires_at: nil,
                    stripe_payment_intent_id: payment_intent_id || order.stripe_payment_intent_id,
                    stripe_charge_id: charge_id || order.stripe_charge_id)
      if order.channel.in?(TicketOrder::DOOR_CARD_CHANNELS) && !order.ticket_listing.door_ahead?
        # Paid standing at the door: they're in. Sold ahead of the door
        # opening, they're on the list to check in on the night.
        order.tickets.where(status: "reserved").update_all(status: "checked_in", checked_in_at: Time.current,
                                                           checked_in_by_id: order.issued_by_id, updated_at: Time.current)
      else
        order.tickets.where(status: "reserved").update_all(status: "valid", updated_at: Time.current)
      end
      order.ticket_order_items.where(status: "reserved").update_all(status: "valid", updated_at: Time.current)
      WalletPasses.changed!(order.tickets)
      # Seats this checkout borrowed from a hold (the members' block, a renewal) are sold now.
      TicketSeatHoldSeat.sold!(order.ticket_listing_id, order.tickets.where.not(seat_id: nil).pluck(:seat_id))
      TaxLine.where(taxable_type: "Ticket", taxable_id: order.tickets.select(:id)).update_all(sale_date: Date.current) unless paid_over_time
      TaxLine.where(taxable_type: "TicketOrderItem", taxable_id: order.ticket_order_items.select(:id)).update_all(sale_date: Date.current)
      post_money!(order) unless paid_over_time
      settled = true
    end

    if settled
      # Sent as a gift: the tickets are transferred now, before the buyer's
      # email is drawn, so it is a receipt with no codes (TicketTransfers).
      TicketTransfers.gift!(order)
      Ticketing::Waitlist.bought!(order)
      TicketSalesSync.sync!(order.ticket_listing.show)
      TicketOrderConfirmationJob.perform_later(order.id) if confirm && order.buyer_email.present?
      TicketingAfterSaleJob.perform_later(order.id)
      # A phone working the door with no connection may have let them in
      # before this payment arrived (Scan to pay, DoorPay).
      TicketDoorActions.paid!(order)
      # Mailing lists (V1.1): what they bought, and the lists they ticked.
      FollowTicketBuyerJob.perform_later(order.id) if order.buyer_email.present?
    end
    return refund_wrong_amount!(order, payment_intent_id, amount_cents) if wrong_amount

    order
  rescue SeatsGone
    refund_late_payment!(order, payment_intent_id)
    order
  end

  # The books lines for a sale through CocoScout (see the class comment).
  # Products bought with the tickets wait in their own advance account.
  def self.sale_lines(order)
    listing = order.ticket_listing
    product_face = product_face_cents(order)
    included_tax = TaxLine.where(taxable_type: "Ticket", taxable_id: order.tickets.select(:id), included: true).sum(:tax_cents)
    # The order's subtotal holds tickets and products together.
    face = order.subtotal_cents - order.discount_cents - included_tax - product_face_with_included_tax(order)
    dims = { show: listing.show, production: listing.production }
    [
      # What a gift certificate paid never reaches the balance (TicketGiftCertificates).
      { account: :cocoscout_balance, amount_cents: order.org_net_cents - order.gift_certificate_cents },
      { account: :gift_certificates_outstanding, amount_cents: order.gift_certificate_cents },
      { account: :ticketing_fees, amount_cents: order.platform_fee_cents + order.processing_cents },
      { account: :fees_paid_by_buyers, amount_cents: -order.buyer_fee_cents },
      { account: :advance_ticket_sales, amount_cents: -face, **dims },
      { account: :advance_product_sales, amount_cents: -product_face, **dims },
      { account: :tax_to_remit, amount_cents: -order.tax_cents, **dims },
      # What a certificate the organization issued took off (1.7): a discount,
      # named in Books, that nets to nothing against the tickets' income.
      *TicketGiftCertificates.used_lines(order.certificate_discount_cents, listing)
    ]
  end

  # What the order's products sold for, without any tax inside their price.
  def self.product_face_cents(order)
    product_face_with_included_tax(order) -
      TaxLine.where(taxable_type: "TicketOrderItem", taxable_id: order.ticket_order_items.select(:id), included: true).sum(:tax_cents)
  end

  def self.product_face_with_included_tax(order)
    order.ticket_order_items.sum("unit_price_cents * quantity").to_i
  end

  def self.post_money!(order)
    return unless order.money_path == "cocoscout" && (order.total_cents.positive? || order.certificate_discount_cents.positive?)

    # An order a certificate brought to $0 moves no money: only Books hears of it.
    if order.total_cents.positive?
      OrgCashEntry.post!(organization: order.organization, entry_type: "ticket_sale", amount_cents: order.org_net_cents - order.gift_certificate_cents,
                         source: order, description: "Tickets #{order.code}", occurred_at: order.paid_at)
    end
    LedgerPosting.post!(organization: order.organization, source: order, kind: "sale",
                        entry_date: order.paid_at.to_date, cash_date: order.paid_at.to_date,
                        memo: "Ticket order #{order.code}", lines: sale_lines(order))
  end

  # Seats count as free again once a hold runs out; this order's own tickets
  # are still "reserved", so check the room without them.
  def self.seats_still_free?(order)
    listing = order.ticket_listing
    if listing.seated?
      # Its own seats, one by one: someone else's ticket, or a hold placed
      # since, means they are gone. A hold that only lent the seat to this
      # checkout does not count.
      seating = Ticketing::Seating.new(listing)
      gone = order.tickets.where.not(seat_id: nil).pluck(:seat_id).any? do |id|
        seating.tickets_by_seat.key?(id) || seating.holds_by_seat[id]&.lent_until.nil? && seating.holds_by_seat.key?(id)
      end
      return false if gone
    end
    requests = order.tickets.includes(:ticket_tier).group_by(&:ticket_tier).transform_values(&:size)
    listing.inventory.fits?(requests)
  end

  def self.ensure_seats_still_free!(order)
    raise SeatsGone unless seats_still_free?(order)
  end

  # The certificate's money is as much a part of the hold as the seats.
  def self.redeem_gift!(order)
    TicketGiftCertificates.redeem!(order)
  rescue TicketGiftCertificates::Gone
    raise SeatsGone
  end

  def self.refund_late_payment!(order, payment_intent_id)
    intent_id = payment_intent_id || order.stripe_payment_intent_id
    Stripe::Refund.create({ payment_intent: intent_id }, { idempotency_key: "ticket-late-refund-#{order.id}" }) if intent_id
    order.update!(status: "canceled", canceled_at: Time.current, stripe_payment_intent_id: intent_id)
    order.tickets.update_all(status: "void", updated_at: Time.current)
    WalletPasses.changed!(order.tickets)
    TicketGiftCertificates.release!(order.ticket_purchase || order)
    Rails.logger.warn("[TicketOrderSettlement] order #{order.id} paid after its seats were gone; refunded")
  end

  def self.refund_wrong_amount!(order, payment_intent_id, amount_cents)
    intent_id = payment_intent_id || order.stripe_payment_intent_id
    Stripe::Refund.create({ payment_intent: intent_id }, { idempotency_key: "ticket-wrong-amount-refund-#{intent_id}" }) if intent_id
    order.update!(status: "canceled", canceled_at: Time.current, stripe_payment_intent_id: intent_id)
    order.tickets.update_all(status: "void", updated_at: Time.current)
    WalletPasses.changed!(order.tickets)
    order.ticket_order_items.update_all(status: "void", updated_at: Time.current)
    TicketGiftCertificates.release!(order.ticket_purchase || order)
    Rails.logger.error("[TicketOrderSettlement] order #{order.id} paid #{amount_cents}c on #{intent_id} but its card owes #{order.card_cents}c; refunded and canceled")
    order
  end

  private_class_method :post_money!, :ensure_seats_still_free!, :redeem_gift!, :refund_late_payment!, :refund_wrong_amount!
end
