# frozen_string_literal: true

# A gift certificate used at checkout (TicketGiftCertificate).
#
# 1.7: a certificate the organization issued is a DISCOUNT. Applying its
# code takes its value off the tickets' prices (Ticket#discount_cents, the
# certificate's part kept in certificate_discount_cents), so sales tax is
# worked out on what the buyer pays, a ticket it brings to $0 carries no
# 50 cents, and the checkout is repriced as for any discount. One worth an
# amount takes it off the cheapest tickets first, so as many as it can
# reach $0; one worth tickets brings that many tickets to $0, the dearest
# first. It takes nothing off products or a donation. Nothing is posted
# when it's issued; the order's sale says "Certificates used"
# (TicketOrderSettlement.sale_lines). A refund of those tickets puts their
# part back on the certificate (return_discount!).
#
# What it takes off is held the way seats are, like the money of a sold
# certificate below: applying a code draws it off the certificate at once
# (a held redemption), paying turns the hold into a redemption, and a hold
# that runs out, or a code the buyer removes, puts it back.
#
# A certificate that was SOLD before 1.7 (promotional false) is payment,
# as it always was: the checkout's total, tax and fees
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
  NOTHING_TO_TAKE_OFF = "This certificate takes nothing off this order. It's good for tickets only."

  # The buyer typed a code on the checkout page. payable: the checkout
  # (TicketPurchase) or, for an order from before checkouts, the order.
  # A membership's perk (1.7): a certificate for the member, in an amount
  # or in tickets, when they join and on each renewal. The Memberships
  # pages call this; TicketGiftCertificateIssuing does it.
  #   TicketGiftCertificates.issue_for_membership!(membership, amount_cents: 1_000)
  #   TicketGiftCertificates.issue_for_membership!(membership, tickets: 2)
  def self.issue_for_membership!(membership, amount_cents: nil, tickets: nil, email: true)
    TicketGiftCertificateIssuing.issue_for_membership!(membership, amount_cents: amount_cents, tickets: tickets, email: email)
  end

  # The certificates waiting for someone, by their email: ones issued to
  # them (an apology, a perk, a thank-you, one sent to them) that still
  # work. For a buyer's own pages.
  def self.waiting_for(organization, email)
    return TicketGiftCertificate.none if email.blank?

    organization.ticket_gift_certificates.usable.where("LOWER(recipient_email) = ?", email.to_s.strip.downcase).order(:created_at)
  end

  def self.apply!(payable, code)
    raise Error, "This order can't be changed anymore." unless payable.pending? && !payable.hold_expired?
    raise Error, "A gift certificate can't pay for a pass yet." if payable.is_a?(TicketPurchase) && payable.ticket_pass_holdings.exists?
    raise Error, "There's nothing left to pay." unless coverable_cents(payable).positive?

    certificate = find_for!(payable, code)
    ActiveRecord::Base.transaction do
      take_off!(payable) if payable.ticket_gift_certificate_id
      certificate.lock!
      raise Error, WRONG_CODE unless certificate.usable?

      if certificate.promotional?
        redemption = certificate.redemptions.create!(amount_cents: 0, status: "held", **owner(payable))
        payable.update!(ticket_gift_certificate: certificate, gift_certificate_cents: 0)
        refresh_discount!(payable)
        raise Error, NOTHING_TO_TAKE_OFF if redemption.reload.amount_cents.zero?
        next
      end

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

    ActiveRecord::Base.transaction { take_off!(payable) }
    payable.reload
  end

  # The certificate comes off the checkout, whichever kind it was: what was
  # held goes back on it, and the checkout is what it was without one.
  def self.take_off!(payable)
    discount = payable.ticket_gift_certificate&.promotional?
    release!(payable)
    payable.update!(ticket_gift_certificate: nil, gift_certificate_cents: 0)
    if discount
      allocate!(payable, nil, cents: 0, tickets: 0)
      reprice!(payable)
    else
      share!(payable)
    end
  end

  # The checkout was repriced (a product added, a deal taken): what's held
  # follows the new total, as far as the certificate goes.
  def self.refresh!(payable)
    return unless payable.ticket_gift_certificate_id
    # The repricing a discount certificate does itself comes back here.
    return if Thread.current[:certificate_repricing]
    return refresh_discount!(payable) if payable.ticket_gift_certificate.promotional?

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
      give_back!(certificate, redemption.amount_cents, redemption.tickets_count)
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
    return if payable.ticket_gift_certificate_id.nil?

    redemption = payable.is_a?(TicketPurchase) ? payable.ticket_gift_certificate_redemptions.where(status: %w[held released redeemed]).order(:id).last
                                                : TicketGiftCertificateRedemption.where(ticket_order: payable, ticket_purchase_id: nil, status: %w[held released redeemed]).order(:id).last
    return if redemption.nil? || redemption.status == "redeemed"

    ActiveRecord::Base.transaction do
      certificate = redemption.ticket_gift_certificate.lock!
      if redemption.status == "released"
        raise Gone if certificate.voided? || certificate.expired?

        if certificate.in_tickets?
          raise Gone if certificate.remaining_tickets < redemption.tickets_count

          certificate.update!(remaining_tickets: certificate.remaining_tickets - redemption.tickets_count)
        else
          raise Gone if certificate.remaining_cents < redemption.amount_cents

          certificate.update!(remaining_cents: certificate.remaining_cents - redemption.amount_cents)
        end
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

  # Refunded tickets that a discount certificate took something off: their
  # part goes back on the certificate, in dollars or in tickets, so a holder
  # whose date was canceled still has it. Nothing for a voided certificate.
  # Books takes "Certificates used" back with it. Returns the cents returned.
  def self.return_discount!(order, refund)
    certificate = order.ticket_gift_certificate
    tickets = Ticket.where(id: refund.ticket_ids).where("certificate_discount_cents > 0").to_a
    return 0 if certificate.nil? || !certificate.promotional? || certificate.voided? || tickets.empty?

    cents = tickets.sum(&:certificate_discount_cents)
    ActiveRecord::Base.transaction do
      certificate.lock!
      give_back!(certificate, cents, tickets.size)
      certificate.redemptions.create!(amount_cents: cents, tickets_count: certificate.in_tickets? ? tickets.size : 0, status: "refunded",
                                      ticket_order: order, ticket_purchase: order.ticket_purchase, ticket_refund: refund)
      refund.update!(certificate_returned_cents: cents, certificate_returned_tickets: certificate.in_tickets? ? tickets.size : 0)
    end
    cents
  end

  # The Books lines for what a discount certificate took off: the tickets'
  # income at their price, and "Certificates used" against it. The two net
  # to nothing, on the same day and the same show, so every total still
  # agrees; they're what a reader of Books sees the discount by. A positive
  # cents is a sale; a negative one takes it back (a refund that put the
  # value back on the certificate).
  def self.used_lines(cents, listing)
    dims = { show: listing.show, production: listing.production }
    [ { account: :certificates_used, amount_cents: cents, **dims }, { account: :ticket_income, amount_cents: -cents, **dims } ]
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
    no_card_cents(orders_of(payable))
  end

  # A discount certificate on a checkout, worked out afresh: what it held
  # goes back, the tickets as they are now take what they can, and the
  # checkout is repriced (tax, fees, and total follow the new prices).
  def self.refresh_discount!(payable)
    ActiveRecord::Base.transaction do
      certificate = payable.ticket_gift_certificate.lock!
      redemption = held_redemption(payable)
      next unless redemption

      cents = certificate.remaining_cents + (certificate.in_tickets? ? 0 : redemption.amount_cents)
      tickets = certificate.remaining_tickets.to_i + redemption.tickets_count
      used_cents, used_tickets = allocate!(payable, certificate, cents: cents, tickets: tickets)
      if certificate.in_tickets?
        certificate.update!(remaining_tickets: tickets - used_tickets)
      else
        certificate.update!(remaining_cents: cents - used_cents)
      end
      redemption.update!(amount_cents: used_cents, tickets_count: certificate.in_tickets? ? used_tickets : 0)
      reprice!(payable)
    end
  end

  # Writes the certificate's part onto the checkout's tickets (nothing, with
  # no certificate), with each ticket's tax redone on its new price.
  # Returns [cents taken off, tickets brought to $0 by a ticket certificate].
  def self.allocate!(payable, certificate, cents:, tickets:)
    orders = orders_of(payable)
    rows = orders.flat_map { |order| order.tickets.reload.to_a }
    own = ->(ticket) { [ ticket.discount_cents - ticket.certificate_discount_cents, 0 ].max }
    open = rows.reject(&:ticket_pass_id).map { |ticket| [ ticket, ticket.price_cents - own.call(ticket) ] }.select { |_, net| net.positive? }
    plan = {}
    if certificate&.in_tickets?
      open.sort_by { |ticket, net| [ -net, ticket.id ] }.first(tickets).each { |ticket, net| plan[ticket.id] = net }
    elsif certificate
      left = cents
      open.sort_by { |ticket, net| [ net, ticket.id ] }.each do |ticket, net|
        break if left.zero?

        plan[ticket.id] = [ net, left ].min
        left -= plan[ticket.id]
      end
    end
    by_order = orders.index_by(&:id)
    rows.each do |ticket|
      off = plan.fetch(ticket.id, 0)
      next if ticket.certificate_discount_cents == off && ticket.discount_cents >= off

      ticket.update!(discount_cents: own.call(ticket) + off, certificate_discount_cents: off)
      TicketCheckout.record_ticket_tax(by_order.fetch(ticket.ticket_order_id), ticket)
    end
    orders.each do |order|
      order.update!(ticket_gift_certificate_id: certificate&.id, gift_certificate_cents: 0,
                    certificate_discount_cents: rows.select { |t| t.ticket_order_id == order.id }.sum { |t| plan.fetch(t.id, 0) })
    end
    [ plan.values.sum, plan.size ]
  end

  def self.reprice!(payable)
    was = Thread.current[:certificate_repricing]
    Thread.current[:certificate_repricing] = true
    payable.is_a?(TicketPurchase) ? payable.price! : TicketCheckout.price!(payable)
  ensure
    Thread.current[:certificate_repricing] = was
  end

  # Back on the certificate, never past what it was issued for.
  def self.give_back!(certificate, cents, tickets)
    if certificate.in_tickets?
      certificate.update!(remaining_tickets: [ certificate.remaining_tickets + tickets, certificate.tickets_count ].min)
    else
      certificate.update!(remaining_cents: [ certificate.remaining_cents + cents, certificate.amount_cents ].min)
    end
  end

  def self.orders_of(payable)
    payable.is_a?(TicketPurchase) ? payable.ticket_orders.to_a : [ payable ]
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
    if certificate && !certificate.voided? && certificate.expired?
      raise Error, "This certificate expired on #{certificate.expires_on.strftime('%B %-d, %Y')}."
    end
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

  private_class_method :find_for!, :held_redemption, :owner, :no_card_cents, :base_cents, :take_off!, :refresh_discount!, :allocate!,
                       :reprice!, :give_back!, :orders_of
end
