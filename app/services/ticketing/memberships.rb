# frozen_string_literal: true

module Ticketing
  # Buying, renewing and running memberships (advanced ticketing §2b). A
  # purchase is a TicketPurchase with no show (as a credit pass is); paid,
  # the membership goes active, its dues post to Membership dues, our 50¢
  # and the processing to Ticketing fees (D4: every sale through our checkout
  # costs the organization fifty cents), and the member gets their card by
  # email. No auto-renew: reminders at 30 and 7 days, and a renew link.
  class Memberships
    class Error < StandardError; end

    BUY_HOLD = 30.minutes

    # months and price_cents: a term other than the level's own, for a
    # membership paid monthly (Ticketing::PaymentPlans).
    def self.start!(level:, renewed_from: nil, email: nil, name: nil, months: nil, price_cents: nil)
      raise Error, "This membership isn't on sale right now." unless level.status == "on_sale"

      starts_on = renewed_from && renewed_from.ends_on >= Date.current ? renewed_from.ends_on + 1 : Date.current
      ActiveRecord::Base.transaction do
        purchase = TicketPurchase.create!(organization: level.organization, channel: "online", expires_at: BUY_HOLD.from_now)
        purchase.ticket_memberships.create!(organization: level.organization, level: level, renewed_from: renewed_from,
                                            holder_name: name.presence || renewed_from&.holder_name, holder_email: email.presence || renewed_from&.holder_email,
                                            starts_on: starts_on, ends_on: starts_on + (months || level.period_months).months - 1.day, price_cents: price_cents || level.price_cents)
        purchase.price!
      end
    end

    def self.settle!(membership, paid_at:)
      membership.with_lock do
        next unless membership.status == "pending"

        membership.update!(status: "active", paid_at: paid_at)
        membership.renewed_from&.update!(status: "renewed") if membership.renewed_from&.status.in?(%w[active expired])
        organization = membership.organization
        if membership.total_cents.positive?
          OrgCashEntry.post!(organization: organization, entry_type: "membership_sale", amount_cents: membership.org_net_cents, source: membership,
                             description: "Membership #{membership.level.name}", occurred_at: paid_at)
          LedgerPosting.post!(organization: organization, source: membership, kind: "sale", entry_date: paid_at.to_date, cash_date: paid_at.to_date,
                              memo: "Membership #{membership.level.name}", lines: [
                                { account: :cocoscout_balance, amount_cents: membership.org_net_cents },
                                { account: :ticketing_fees, amount_cents: membership.platform_fee_cents + membership.processing_cents },
                                { account: :fees_paid_by_buyers, amount_cents: -membership.buyer_fee_cents },
                                { account: :membership_dues, amount_cents: -(membership.price_cents - membership.included_tax_cents) },
                                ({ account: :tax_to_remit, amount_cents: -membership.tax_cents } if membership.tax_cents.positive?)
                              ].compact)
          MembershipTax.record!(membership)
        end
        if membership.holder_email.present?
          membership.update!(follower: Follower.for!(organization, membership.holder_email, name: membership.holder_name, consented: false))
          # A term charged to the saved card gets its receipt, not a welcome.
          TicketMembershipMailer.welcome(membership).deliver_later unless TicketPlanPayment.exists?(made: membership)
        end
        certificate_perks!(membership)
        # Renewing on the card, or paying monthly: the plan starts with this payment's card.
        PaymentPlans.activate!(membership, membership.ticket_purchase&.stripe_payment_intent_id) if membership.renews
      end
    end

    # The level's two certificate perks (1.7, §4): a gift certificate when
    # they join and on each renewal, and tickets to bring a friend. A member
    # who pays monthly gets them once per period of the level, not with
    # every month's payment. Never why a membership doesn't settle.
    def self.certificate_perks!(membership)
      return if membership.holder_email.blank?

      perks = membership.perks.to_h
      amount = perks["certificate_cents"].to_i
      guests = perks["guest_tickets"].to_i
      return unless amount.positive? || guests.positive?

      if membership.pay_mode == "monthly"
        since = membership.level.period_months.months.ago
        return if membership.organization.ticket_gift_certificates.where(origin: "membership").where("LOWER(recipient_email) = ?", membership.holder_email.downcase)
                            .where("ticket_gift_certificates.created_at > ?", since).exists?
      end
      TicketGiftCertificates.issue_for_membership!(membership, amount_cents: amount) if amount.positive?
      TicketGiftCertificates.issue_for_membership!(membership, tickets: guests) if guests.positive?
    rescue StandardError => e
      Rails.error.report(e, handled: true, context: { membership_id: membership.id })
    end

    # Daily: memberships past their end expire; reminders go 30 and 7 days
    # before the end to anyone who can renew.
    def self.sweep!(today = Date.current)
      # One whose card is still being tried (three tries over 7 days) isn't expired under it.
      TicketMembership.active.where("ends_on < ?", today).find_each { |m| m.update!(status: "expired") unless m.renews && m.ends_on >= today - 8 }
      TicketMembership.active.includes(:level).where("ends_on <= ?", today + 30).find_each do |m|
        next unless m.holder_email.present? && m.level.status == "on_sale"
        # One that renews on the card has its own reminders (PaymentPlans.remind!).
        next if m.renews

        due = m.days_left(today) <= 7 ? 2 : 1
        next if m.renewal_reminders >= due

        m.update!(renewal_reminders: due)
        TicketMembershipMailer.renewal(m).deliver_later
      end
    end

    # The seats a members-only block gives this member: free seats held for
    # members in the type's zone, best first, let go of the hold so the
    # checkout can take them.
    def self.members_block_seats(listing, tier, count)
      ids = tier.base_tier.zone_sections.map(&:id)
      rows = TicketSeatHoldSeat.joins(:ticket_seat_hold, :seat).merge(TicketSeatHold.live).merge(TicketSeatHoldSeat.keeping)
                               .where(ticket_listing_id: listing.id, ticket_seat_holds: { kind: "members" })
                               .where(seats: { seat_section_id: ids, killed: false }).includes(:seat).order("seats.best_rank").to_a
                               .select { |row| tier.base_tier.sells_seat?(row.seat) }.first(count)
      rows.map(&:seat_id)
    end

    # The member's checkout borrows those seats from the block for as long as
    # its hold lasts. Called inside the checkout's transaction: a checkout
    # that fails takes nothing, and one nobody pays for gives them back.
    def self.lend_block_seats!(listing, seat_ids, until_time)
      rows = TicketSeatHoldSeat.joins(:ticket_seat_hold).merge(TicketSeatHold.live).where(ticket_listing_id: listing.id, seat_id: seat_ids, ticket_seat_holds: { kind: "members" })
      TicketSeatHoldSeat.lend!(TicketSeatHoldSeat.where(id: rows.select(:id)), until_time)
    end

    # One zone up (the next dearer seated type) for a member whose level
    # upgrades: the best seats free there, as many as the party.
    def self.upgrade_seats(listing, tier, count, seating:)
      seated = listing.ticket_tiers.active.reject(&:bundle?).reject(&:pay_what_you_can?).select(&:seated_zone?)
      upper = seated.select { |t| t.price_cents > tier.base_tier.price_cents }.min_by(&:price_cents)
      return [] unless upper

      pick = BestAvailable.pick(listing, upper, count, seating: seating)
      pick ? pick.seats.map(&:id) : []
    end
  end
end
