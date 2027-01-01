# frozen_string_literal: true

# A purchase's money arrived: every show's order in it settles
# (TicketOrderSettlement: its tickets, its show's balance and books, its
# financials). Idempotent, like the order's: the webhook and the buyer's
# return both call it. The first order records the payment's ids.
#
# Money that arrives after the hold ran out still counts when every show
# still has the seats. If any show's are gone, the whole purchase is refunded
# rather than half of it kept.
class TicketPurchaseSettlement
  # amount_cents: what the card paid; it must be the purchase's total (see
  # TicketOrderSettlement.settle!). Anything else is refunded and canceled.
  def self.settle!(purchase, payment_intent_id: nil, charge_id: nil, amount_cents: nil)
    # A season or a pass paid over time: this is its first payment, not the
    # whole sale. The seats are held and the rest follows (Ticketing::SeatPayments).
    if Ticketing::SeatPayments.plans_for(purchase).exists?
      Ticketing::SeatPayments.first_paid!(purchase, payment_intent_id: payment_intent_id, charge_id: charge_id, amount_cents: amount_cents)
      Ticketing::SeasonCards.activate!(purchase, payment_intent_id || purchase.stripe_payment_intent_id) if Ticketing::SeatPayments.plan_for(purchase)&.active?
      return purchase
    end

    go = false
    purchase.with_lock do
      next if purchase.paid? || purchase.status == "canceled"

      if amount_cents && amount_cents != purchase.card_cents
        Rails.logger.error("[TicketPurchaseSettlement] purchase #{purchase.id} paid #{amount_cents}c but its card owes #{purchase.card_cents}c")
        refund_late_payment!(purchase, payment_intent_id)
        next
      end

      orders = purchase.ticket_orders.to_a
      late = purchase.hold_expired? || purchase.status == "expired"
      if late && orders.any? { |order| order.status.in?(%w[pending expired]) && !TicketOrderSettlement.seats_still_free?(order) }
        refund_late_payment!(purchase, payment_intent_id)
        next
      end

      # A gift certificate's held money is spent for good; gone (a late
      # payment, the certificate spent elsewhere meanwhile), the payment goes back.
      begin
        TicketGiftCertificates.redeem!(purchase)
      rescue TicketGiftCertificates::Gone
        refund_late_payment!(purchase, payment_intent_id)
        next
      end

      purchase.update!(status: "paid", paid_at: Time.current, expires_at: nil,
                       stripe_payment_intent_id: payment_intent_id || purchase.stripe_payment_intent_id,
                       stripe_charge_id: charge_id || purchase.stripe_charge_id)
      go = true
    end
    return purchase unless go

    orders = purchase.ticket_orders.to_a
    orders.each_with_index do |order, index|
      TicketOrderSettlement.settle!(order, payment_intent_id: (payment_intent_id if index.zero?),
                                           charge_id: (charge_id if index.zero?), seats_checked: true, confirm: orders.size == 1)
    end
    # Several shows: one email with all of them.
    TicketPurchaseConfirmationJob.perform_later(purchase.id) if orders.size > 1
    settle_passes!(purchase, payment_intent_id)
    settle_memberships!(purchase, payment_intent_id)
    purchase.ticket_subscriptions.each { |subscription| Ticketing::Subscriptions.settle!(subscription, paid_at: purchase.paid_at || Time.current) }
    # A subscriber who checked the box keeps this card to renew next season with one button.
    Ticketing::SeasonCards.activate!(purchase, payment_intent_id || purchase.stripe_payment_intent_id)
    settle_donations!(purchase, payment_intent_id)
    purchase
  end

  # A donation in the purchase is given: its money to the balance and to
  # Donations in the books, and its thank-you sent (Ticketing::Donations).
  # When no order in the purchase took money (a donation show's $0.00
  # tickets, or the donation page), the first one records what Stripe took.
  def self.settle_donations!(purchase, payment_intent_id)
    donations = purchase.ticket_donations.to_a
    return if donations.empty?

    order = purchase.primary_order
    donations.each { |donation| Ticketing::Donations.settle!(donation, paid_at: purchase.paid_at || Time.current, order: order) }
    # "Give monthly": the plan starts with this payment's card.
    Ticketing::MonthlyGiving.activate!(purchase, payment_intent_id || purchase.stripe_payment_intent_id)
    carried = purchase.ticket_orders.any? { |o| o.total_cents.positive? } || purchase.ticket_pass_holdings.any? || purchase.ticket_memberships.any?
    record_stripe_fee!(donations.first, payment_intent_id || purchase.stripe_payment_intent_id) unless carried
    donations.each { |donation| CocoScoutLedgerPoster.post_for!(donation.reload) }
  end

  # Memberships in the purchase go active, their dues posted; with nothing
  # else to carry it, the first one records what Stripe took.
  def self.settle_memberships!(purchase, payment_intent_id)
    memberships = purchase.ticket_memberships.to_a
    return if memberships.empty?

    memberships.each { |membership| Ticketing::Memberships.settle!(membership, paid_at: purchase.paid_at || Time.current) }
    record_stripe_fee!(memberships.first, payment_intent_id || purchase.stripe_payment_intent_id) if purchase.ticket_orders.empty? && purchase.ticket_pass_holdings.empty?
    memberships.each { |membership| CocoScoutLedgerPoster.post_for!(membership.reload) }
    FollowTicketBuyerJob.perform_later(purchase_id: purchase.id) if purchase.follow_list_ids.present?
  end

  # Credit passes in the purchase go live, their money held; with no ticket
  # order to carry it, the first one records what Stripe took.
  def self.settle_passes!(purchase, payment_intent_id)
    holdings = purchase.ticket_pass_holdings.to_a
    return if holdings.empty?

    holdings.each { |holding| TicketPassCredits.settle!(holding, paid_at: purchase.paid_at || Time.current) }
    record_stripe_fee!(holdings.first, payment_intent_id || purchase.stripe_payment_intent_id) if purchase.ticket_orders.empty?
    holdings.each { |holding| CocoScoutLedgerPoster.post_for!(holding.reload) }
    TicketPassConfirmationJob.perform_later(purchase.id)
    FollowTicketBuyerJob.perform_later(purchase_id: purchase.id)
  end

  def self.record_stripe_fee!(holding, intent_id)
    return if intent_id.blank? || holding.stripe_fee_cents.present?

    intent = Stripe::PaymentIntent.retrieve({ id: intent_id, expand: [ "latest_charge.balance_transaction" ] })
    fee = intent.latest_charge&.balance_transaction&.fee
    holding.update_columns(stripe_fee_cents: fee) if fee
  rescue Stripe::StripeError => e
    Rails.logger.warn("[TicketPurchaseSettlement] #{holding.class.name} #{holding.id}: couldn't read Stripe's fee: #{e.message}")
  end

  def self.refund_late_payment!(purchase, payment_intent_id)
    intent_id = payment_intent_id || purchase.stripe_payment_intent_id
    Stripe::Refund.create({ payment_intent: intent_id }, { idempotency_key: "ticket-purchase-late-refund-#{purchase.id}" }) if intent_id
    now = Time.current
    purchase.update!(status: "canceled", stripe_payment_intent_id: intent_id)
    TicketGiftCertificates.release!(purchase)
    purchase.ticket_orders.each do |order|
      order.update!(status: "canceled", canceled_at: now)
      order.tickets.update_all(status: "void", updated_at: now)
      WalletPasses.changed!(order.tickets)
    end
    purchase.ticket_donations.where(status: "pending").update_all(status: "canceled", updated_at: now)
    Rails.logger.warn("[TicketPurchaseSettlement] purchase #{purchase.id} paid after its seats were gone; refunded")
  end

  private_class_method :refund_late_payment!, :settle_passes!, :settle_donations!, :record_stripe_fee!
end
