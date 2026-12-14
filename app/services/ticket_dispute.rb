# frozen_string_literal: true

# A buyer disputed their card charge with their bank. Stripe takes the
# disputed amount back, plus its $15 fee, out of CocoScout's balance — so it
# comes out of the theater's money, in the cash ledger and the books. Winning
# the dispute brings both back. Evidence is submitted from Stripe's dashboard
# for now (check-in time and the buyer's details are on the order).
#
# The charge can be for a ticket order, or for something bought with no
# order: a pass (a "They choose" season is one), a membership, a donation
# given by itself, or a course registration (disputed). Each is handled the
# same way, with the record as the source.
class TicketDispute
  STRIPE_FEE_CENTS = 1_500

  def self.handle(dispute, event_type)
    record = disputed(dispute.payment_intent.presence, dispute.charge.presence)
    return unless record

    record.update_columns(stripe_dispute_id: dispute.id) if record.is_a?(TicketOrder) && dispute.respond_to?(:id) && dispute.id.present?
    case event_type
    when "charge.dispute.created" then opened!(record, dispute.amount.to_i)
    when "charge.dispute.closed" then closed!(record) if dispute.status == "won"
    end
  end

  # What the disputed charge paid for. Tickets moved to another date share
  # their payment with the order they came from; the dispute belongs to the
  # first, the one the buyer paid. A checkout with no order that took money
  # is its pass, membership, or donation.
  def self.disputed(payment_intent, charge)
    find = lambda do |scope|
      (payment_intent && scope.where(stripe_payment_intent_id: payment_intent).order(:id).first) ||
        (charge && scope.where(stripe_charge_id: charge).order(:id).first)
    end
    order = find.call(TicketOrder)
    return order if order

    purchase = find.call(TicketPurchase)
    record = purchase && (purchase.ticket_pass_holdings.first || purchase.ticket_memberships.first || purchase.ticket_donations.first)
    record || find.call(CourseRegistration)
  end

  def self.opened!(record, amount_cents)
    cents = amount_cents + STRIPE_FEE_CENTS
    organization = record.organization
    OrgCashEntry.post!(organization: organization, entry_type: "ticket_dispute", amount_cents: -cents,
                       source: record, description: memo(record))
    TicketingNotifier.notify(organization, :dispute, variables: TicketingNotificationContent.dispute(record, opened: true, amount_cents: amount_cents),
                                                     about: record, occasion: "opened", once: true)
    LedgerPosting.post!(organization: organization, source: record, kind: "dispute",
                        entry_date: Date.current, cash_date: Date.current, memo: memo(record),
                        lines: [
                          { account: :cocoscout_balance, amount_cents: -cents },
                          { account: :other_expenses, amount_cents: cents, **dims(record) }
                        ])
  end

  def self.closed!(record)
    entry = OrgCashEntry.find_by(source_type: record.class.polymorphic_name, source_id: record.id, entry_type: "ticket_dispute")
    OrgCashEntry.unpost!(source: record, entry_type: "ticket_dispute")
    LedgerPosting.unpost!(source: record, kind: "dispute")
    return unless entry

    TicketingNotifier.notify(record.organization, :dispute, variables: TicketingNotificationContent.dispute(record, opened: false, amount_cents: -entry.amount_cents - STRIPE_FEE_CENTS),
                                                            about: record, occasion: "won", once: true)
  end

  def self.open?(record)
    OrgCashEntry.exists?(source_type: record.class.polymorphic_name, source_id: record.id, entry_type: "ticket_dispute")
  end

  def self.memo(record)
    case record
    when TicketOrder then "Disputed ticket charge #{record.code}"
    when TicketPassHolding then "Disputed charge for #{record.ticket_pass.name}"
    when TicketMembership then "Disputed charge for a #{record.level.name} membership"
    when TicketDonation then "Disputed donation"
    when CourseRegistration then "Disputed charge for #{record.course_offering.title}"
    end
  end

  # The show and production the loss is counted under in the books.
  def self.dims(record)
    case record
    when TicketOrder then { show: record.ticket_listing.show, production: record.ticket_listing.production }
    when TicketDonation then { show: record.ticket_listing&.show, production: record.production }.compact
    when CourseRegistration then { production: record.course_offering&.production }.compact
    else {}
    end
  end

  private_class_method :memo, :dims
end
