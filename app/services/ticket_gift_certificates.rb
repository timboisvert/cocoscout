# frozen_string_literal: true

# A gift certificate paying at checkout (TicketGiftCertificate). The
# certificate is payment, not a discount: the checkout's total, tax and fees
# are what they'd be with a card; the certificate covers as much of the total
# as it has, and the card pays the rest (TicketPurchase#card_cents).
#
# Its money is held the way seats are: applying a code draws the amount off
# the certificate at once (a held redemption), so two checkouts can't spend
# the same dollars; paying turns the hold into a redemption, and a hold that
# runs out, or a code the buyer removes, puts the money back. A refund puts
# its share back on the certificate rather than on a card.
#
# What a certificate pays never reaches the organization's CocoScout balance
# (they took that money when they sold the certificate, outside CocoScout):
# only the card's part does, so an order's balance credit is org_net less
# gift_certificate_cents, and the books carry the rest against "Gift
# certificates outstanding". Card processing is charged on what the card
# pays, nothing when it pays nothing; our 50¢ a ticket stands either way.
# When buyers pay the fees, the total follows: the tickets, our 50¢s, and
# processing on the card's part only, so a certificate that pays everything
# pays no processing at all ($20.50 for a $20 ticket, not $21.42).
class TicketGiftCertificates
  class Error < StandardError; end
  # At settlement the held money is gone (a late payment after the hold ran
  # out, and someone else spent the certificate meanwhile).
  class Gone < StandardError; end

  WRONG_CODE = "That code isn't right. Check it against the certificate and try again."

  # The buyer typed a code on the checkout page. payable: the checkout
  # (TicketPurchase) or, for an order from before checkouts, the order.
  def self.apply!(payable, code)
    raise Error, "This order can't be changed anymore." unless payable.pending? && !payable.hold_expired?
    raise Error, "A gift certificate can't pay for a pass yet." if payable.is_a?(TicketPurchase) && payable.ticket_pass_holdings.exists?
    raise Error, "There's nothing left to pay." unless coverable_cents(payable).positive?

    certificate = find_for!(payable, code)
    ActiveRecord::Base.transaction do
      release!(payable) if payable.ticket_gift_certificate_id
      certificate.lock!
      raise Error, WRONG_CODE unless certificate.usable?

      amount = [ certificate.remaining_cents, coverable_cents(payable) ].min
      certificate.update!(remaining_cents: certificate.remaining_cents - amount)
      certificate.redemptions.create!(amount_cents: amount, status: "held", **owner(payable))
      payable.update!(ticket_gift_certificate: certificate, gift_certificate_cents: amount)
      share!(payable)
    end
    payable.reload
  end

  # The buyer took the code off again.
  def self.remove!(payable)
    raise Error, "This order can't be changed anymore." unless payable.pending? && !payable.hold_expired?

    ActiveRecord::Base.transaction do
      release!(payable)
      payable.update!(ticket_gift_certificate: nil, gift_certificate_cents: 0)
      share!(payable)
    end
    payable.reload
  end

  # The checkout was repriced (a product added, a deal taken): what's held
  # follows the new total, as far as the certificate goes.
  def self.refresh!(payable)
    return unless payable.ticket_gift_certificate_id

    ActiveRecord::Base.transaction do
      certificate = payable.ticket_gift_certificate.lock!
      redemption = held_redemption(payable)
      held = redemption&.amount_cents.to_i
      want = [ certificate.remaining_cents + held, coverable_cents(payable) ].min
      if redemption && want != held
        certificate.update!(remaining_cents: certificate.remaining_cents + held - want)
        redemption.update!(amount_cents: want)
      end
      payable.update!(gift_certificate_cents: redemption ? want : payable.gift_certificate_cents) if redemption
      share!(payable)
    end
  end

  # The hold ran out, or the checkout was swapped or canceled: the money
  # goes back on the certificate. The checkout keeps what it would have
  # paid, so a payment that still arrives is checked against the right
  # amount (and redeem! takes the money again if it's still there).
  def self.release!(payable)
    redemption = held_redemption(payable)
    return unless redemption

    ActiveRecord::Base.transaction do
      certificate = redemption.ticket_gift_certificate.lock!
      certificate.update!(remaining_cents: certificate.remaining_cents + redemption.amount_cents)
      redemption.update!(status: "released")
    end
  end

  # Holds that ran out, in one sweep (ExpireTicketHoldsJob).
  def self.release_stale!(at = Time.current)
    TicketGiftCertificateRedemption.held.where(ticket_purchase_id: TicketPurchase.stale(at).select(:id)).includes(:ticket_purchase).find_each do |r|
      release!(r.ticket_purchase)
    end
    TicketGiftCertificateRedemption.held.where(ticket_purchase_id: nil, ticket_order_id: TicketOrder.stale(at).select(:id)).includes(:ticket_order).find_each do |r|
      release!(r.ticket_order)
    end
  end

  # The checkout is paid: the held money is spent for good. Idempotent. A
  # hold that was released (a late payment) takes the money again if the
  # certificate still has it, and raises Gone if it doesn't.
  def self.redeem!(payable)
    return if payable.gift_certificate_cents.to_i.zero?

    redemption = payable.is_a?(TicketPurchase) ? payable.ticket_gift_certificate_redemptions.where(status: %w[held released redeemed]).order(:id).last
                                                : TicketGiftCertificateRedemption.where(ticket_order: payable, ticket_purchase_id: nil, status: %w[held released redeemed]).order(:id).last
    return if redemption.nil? || redemption.status == "redeemed"

    ActiveRecord::Base.transaction do
      certificate = redemption.ticket_gift_certificate.lock!
      if redemption.status == "released"
        raise Gone if certificate.voided? || certificate.remaining_cents < redemption.amount_cents

        certificate.update!(remaining_cents: certificate.remaining_cents - redemption.amount_cents)
      end
      redemption.update!(status: "redeemed")
    end
  end

  # A refund's share goes back on the certificate (TicketOrderRefund).
  def self.refund!(order, refund, cents)
    return unless cents.positive? && order.ticket_gift_certificate

    ActiveRecord::Base.transaction do
      certificate = order.ticket_gift_certificate.lock!
      certificate.update!(remaining_cents: certificate.remaining_cents + cents)
      certificate.redemptions.create!(amount_cents: cents, status: "refunded", ticket_order: order, ticket_purchase: order.ticket_purchase, ticket_refund: refund)
    end
  end

  # How much of a refund of `amount` goes back on the certificate: the
  # certificate's part first, up to what it paid of this order and hasn't
  # had back yet; the card gets whatever's left.
  def self.refund_share_cents(order, amount_cents)
    paid = order.gift_certificate_cents.to_i
    return 0 unless paid.positive?

    returned = order.ticket_refunds.succeeded.sum(:gift_certificate_cents)
    [ paid - returned, amount_cents, 0 ].sort[1]
  end

  # The checkout's certificate money, shared onto its shows' orders in
  # proportion to their totals, and every order's processing redone on what
  # the card pays (nothing when it pays nothing). When buyers pay the fees,
  # each order's fee and total are redone with it: its own 50¢s plus its
  # share of the card's processing, so every show still nets exactly its
  # tickets. With no certificate it restores what TicketPricing quoted.
  def self.share!(payable)
    orders = payable.is_a?(TicketPurchase) ? payable.ticket_orders.to_a : [ payable ]
    return if orders.empty?

    gift = payable.gift_certificate_cents.to_i
    in_person = orders.any? { |order| order.channel == "door_tap" }
    bases = orders.map { |order| base_cents(order) }
    through_us = orders.first.money_path == "cocoscout"
    buyer_pays = through_us && orders.first.fee_mode == "buyer"
    card = if buyer_pays
      owed = no_card_cents(orders) - gift
      owed.positive? ? TicketPricing.gross_up(owed, in_person: in_person) : 0
    else
      orders.sum(&:total_cents) - gift
    end
    processing_total = card.positive? && through_us ? TicketPricing.processing_cents(card, in_person: in_person) : 0
    processing = TicketPricing.share(processing_total, bases)
    totals = orders.each_with_index.map do |order, index|
      buyer_pays ? bases[index] + order.platform_fee_cents + processing[index] : order.total_cents
    end
    gifts = TicketPricing.share(gift, totals)
    ActiveRecord::Base.transaction do
      orders.each_with_index do |order, index|
        order.update!(ticket_gift_certificate_id: payable.ticket_gift_certificate_id, gift_certificate_cents: gifts[index],
                      processing_cents: processing[index], total_cents: totals[index],
                      buyer_fee_cents: buyer_pays ? totals[index] - bases[index] : order.buyer_fee_cents,
                      org_net_cents: totals[index] - processing[index] - order.platform_fee_cents)
      end
      if payable.is_a?(TicketPurchase)
        # A donation in the checkout is the card's alone: priced against what
        # the card still pays for the tickets.
        donations = payable.ticket_donations.where(status: "pending").to_a
        donations.each { |donation| donation.price!(alongside_cents: [ totals.sum - gift, 0 ].max) }
        lines = orders + payable.ticket_pass_holdings.to_a + payable.ticket_memberships.to_a + donations
        payable.update!(processing_cents: lines.sum(&:processing_cents), buyer_fee_cents: lines.sum(&:buyer_fee_cents),
                        org_net_cents: lines.sum(&:org_net_cents), total_cents: lines.sum(&:total_cents))
      end
    end
  end

  # What a certificate can pay for: the tickets and products as they'd cost
  # with no card at all, so no processing (and our 50¢s on top when buyers
  # pay the fees). Never a donation, which is the card's alone (a gift
  # certificate pays for tickets, not for a gift).
  def self.coverable_cents(payable)
    no_card_cents(payable.is_a?(TicketPurchase) ? payable.ticket_orders.to_a : [ payable ])
  end

  def self.no_card_cents(orders)
    orders.sum do |order|
      buyer_pays = order.money_path == "cocoscout" && order.fee_mode == "buyer"
      buyer_pays ? base_cents(order) + order.platform_fee_cents : order.total_cents
    end
  end

  # The order's tickets and products, tax added on top included: its total
  # before any fees.
  def self.base_cents(order)
    order.subtotal_cents - order.discount_cents + order.tax_cents
  end

  # The code's certificate, when it's good for every show in the checkout.
  # A code that doesn't exist, is spent or was voided all get one answer, so
  # a guesser learns nothing; a real code on the wrong show is told where it
  # does work, since whoever holds it already knows it.
  def self.find_for!(payable, code)
    normalized = TicketGiftCertificate.normalize_code(code)
    certificate = payable.organization.ticket_gift_certificates.find_by(code: normalized)
    raise Error, WRONG_CODE unless certificate&.usable?

    listings = (payable.is_a?(TicketPurchase) ? payable.ticket_orders.map(&:ticket_listing) : [ payable.ticket_listing ]).uniq
    outside = listings.reject { |listing| certificate.covers?(listing) }
    if outside.any?
      raise Error, "This certificate is good for #{certificate.production_names.to_sentence}, not #{outside.map(&:display_title).uniq.to_sentence}."
    end

    certificate
  end

  def self.held_redemption(payable)
    if payable.is_a?(TicketPurchase)
      payable.ticket_gift_certificate_redemptions.held.order(:id).last
    else
      TicketGiftCertificateRedemption.held.where(ticket_order: payable, ticket_purchase_id: nil).order(:id).last
    end
  end

  def self.owner(payable)
    payable.is_a?(TicketPurchase) ? { ticket_purchase: payable, ticket_order: payable.primary_order } : { ticket_order: payable }
  end

  private_class_method :find_for!, :held_redemption, :owner, :no_card_cents, :base_cents
end
