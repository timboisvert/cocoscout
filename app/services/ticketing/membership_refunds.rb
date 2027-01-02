# frozen_string_literal: true

module Ticketing
  # Refund on a membership, all or part (the 1.7 plan's "Fix on main first"
  # item 5; Tim, 2026-12-13). The manager enters the amount; the member's
  # page shows what they saved with the membership so far, and nothing is
  # taken off by itself ("Shown, not subtracted").
  #
  # A refund that gives back everything left ends the membership today and,
  # like a pass or a donation refund, gives back our 50¢, so the
  # organization gives up that much less than the member gets. A part refund
  # only gives money back: the member keeps the membership and its perks
  # until it ends ("Stays active"), and our 50¢ stands. Either way the card
  # processing isn't given back by the card processor, so it stays the
  # organization's cost, as on a ticket.
  #
  # The money: the organization's balance gives up its part
  # (OrgCashEntry membership_refund, from its own sale's money while that's
  # still waiting its two days), the card gets the whole amount back, our
  # 50¢ is CocoScout's ledger's (CocoScoutLedgerPoster), the card processor's
  # refund line is matched (StripeTransactionMatcher), and Books takes the
  # dues and the fees the buyer paid back in proportion.
  class MembershipRefunds
    class Error < StandardError; end

    def self.refund!(membership, amount_cents:, by: nil)
      left = membership.refundable_cents
      raise Error, "This membership wasn't paid by card, so there's nothing to refund here." unless membership.paid_by_card?
      raise Error, "This membership has been refunded in full." unless left.positive?
      raise Error, "Enter an amount to refund." unless amount_cents.to_i.positive?
      raise Error, "You can refund at most #{money(left)}." if amount_cents > left

      organization = membership.organization
      refund = nil
      full = nil
      OrgCashEntry.with_org_lock(organization) do
        # Again under the lock, counting a refund still on its way, so a
        # second click can't give back more than was paid.
        left = membership.total_cents - membership.refunds.where(status: %w[pending succeeded]).sum(:amount_cents)
        raise Error, "You can refund at most #{money([ left, 0 ].max)}." if amount_cents > left

        full = amount_cents == left
        waived = full ? [ membership.platform_fee_cents, amount_cents ].min : 0
        debit = amount_cents - waived
        # What this membership put in the balance has to be there still, or
        # the refund is refused, never paid from someone else's money (the
        # rule a donation refund follows). Its own money still waiting its
        # two days counts.
        kept = membership.org_net_cents - membership.refunds.succeeded.sum(:org_debit_cents)
        available = OrgCashEntry.available_cents(organization) + CocoScoutBalance.own_settling_cents(membership, "membership_sale")
        # Its sales tax goes back with it, so the refund may spend that much of what's set aside.
        available += [ tax_back(membership, membership.total_cents - left, amount_cents), SalesTaxSetAside.cents(organization) ].min
        if available < [ kept, debit ].min
          raise Error, "Your CocoScout balance has #{money([ available, 0 ].max)}, not enough to refund #{money(debit)}. " \
                       "This membership's money was already spent or withdrawn."
        end

        refund = membership.refunds.create!(organization: organization, refunded_by: by, amount_cents: amount_cents,
                                            platform_fee_waived_cents: waived, org_debit_cents: debit)
        if debit.nonzero?
          OrgCashEntry.post!(organization: organization, entry_type: "membership_refund", amount_cents: -debit, source: refund,
                             description: "Membership refund, #{membership.level.name}")
        end
      end

      stripe_refund = Stripe::Refund.create({ payment_intent: membership.ticket_purchase.stripe_payment_intent_id, amount: amount_cents,
                                              metadata: { ticket_membership_refund_id: refund.id } },
                                            { idempotency_key: "membership-refund-#{refund.id}" })

      ActiveRecord::Base.transaction do
        refunded_before = membership.refunded_cents
        refund.update!(status: "succeeded", stripe_refund_id: stripe_refund.id)
        membership.update!(status: "canceled") if full && membership.status == "active"
        LedgerPosting.post!(organization: organization, source: refund, kind: "refund", entry_date: Date.current, cash_date: Date.current,
                            memo: "Membership refund, #{membership.level.name}", lines: books_lines(membership, refund, refunded_before))
        MembershipTax.reverse!(membership, tax_back(membership, refunded_before, refund.amount_cents))
      end
      CocoScoutLedgerPoster.post_for!(refund.reload)
      refund
    rescue Stripe::StripeError => e
      if refund
        OrgCashEntry.unpost!(source: refund, entry_type: "membership_refund")
        refund.update!(status: "failed", error: e.message)
      end
      raise Error, "The card processor couldn't refund it: #{e.message}"
    end

    # The member got the amount back from the balance's part and our 50¢.
    # What comes off the books is the dues and the fees the buyer paid, in
    # proportion to the whole, worked out on what's been refunded in all so
    # the parts add up to the whole to the cent.
    def self.books_lines(membership, refund, refunded_before)
      total = membership.total_cents
      buyer_fees = ->(refunded) { total.zero? ? 0 : (refunded * membership.buyer_fee_cents.to_r / total).round }
      fees_back = buyer_fees.call(refunded_before + refund.amount_cents) - buyer_fees.call(refunded_before)
      tax = tax_back(membership, refunded_before, refund.amount_cents)
      [ { account: :cocoscout_balance, amount_cents: -refund.org_debit_cents },
        { account: :membership_dues, amount_cents: refund.amount_cents - fees_back - tax },
        ({ account: :tax_to_remit, amount_cents: tax } if tax.positive?),
        { account: :fees_paid_by_buyers, amount_cents: fees_back },
        { account: :ticketing_fees, amount_cents: -refund.platform_fee_waived_cents } ].compact
    end

    # The sales tax in a refund (Ticketing::MembershipTax): its share of
    # the whole, worked out on what's been refunded in all, as the fees are.
    def self.tax_back(membership, refunded_before, amount_cents)
      total = membership.total_cents
      return 0 if total.zero? || membership.tax_cents.zero?

      share = ->(refunded) { (refunded * membership.tax_cents.to_r / total).round }
      share.call(refunded_before + amount_cents) - share.call(refunded_before)
    end

    # What the member saved with the membership so far: the discounts on the
    # tickets they purchased with it. Shown on the refund, never taken off.
    def self.saved(membership)
      tickets = Ticket.joins(:ticket_order).where(ticket_orders: { ticket_membership_id: membership.id }).where(status: Ticket::SOLD_STATUSES)
      { cents: tickets.sum(:discount_cents), orders: tickets.where("tickets.discount_cents > 0").distinct.count(:ticket_order_id) }
    end

    def self.money(cents) = ActiveSupport::NumberHelper.number_to_currency(cents / 100.0)
    private_class_method :books_lines, :tax_back, :money
  end
end
