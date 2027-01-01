# frozen_string_literal: true

# A buyer disputed their card charge with their bank. Stripe takes the
# disputed amount back, plus its $15 fee, out of CocoScout's balance — so it
# comes out of the theater's money, in the cash ledger and the books. Winning
# the dispute brings back the amount; Stripe keeps the fee, so the fee stays
# out (2026-12-16). Evidence is submitted from Stripe's dashboard
# for now (check-in time and the buyer's details are on the order). Where
# the dispute stands (waiting for a response, with the bank, won, lost) is
# ChargeDispute, which the notices read.
#
# A bank can also send an inquiry first. Stripe takes nothing for one unless
# it becomes a dispute, so nothing leaves the organization's money until then
# (settle!, 2026-12-16).
#
# The charge can be for a ticket order, or for something bought with no
# order: a pass (a "They choose" season is one), a membership, a donation
# given by itself, a course registration, an invoice paid on its page, or a
# contract payment paid by card (disputed). Each is handled the same way,
# with the record as the source.
class TicketDispute
  STRIPE_FEE_CENTS = 1_500

  def self.handle(dispute)
    record = disputed(dispute.payment_intent.presence, dispute.charge.presence)
    return unless record

    record.update_columns(stripe_dispute_id: dispute.id) if record.is_a?(TicketOrder) && dispute.respond_to?(:id) && dispute.id.present?
    # Where it stands (ChargeDispute), on every event: a response sent moves
    # it to the bank's review, which is when the notices stop asking for one.
    ChargeDispute.record!(record, dispute) if dispute.respond_to?(:id)
    settle!(record, dispute)
    return unless dispute.status == "warning_needs_response"

    TicketingNotifier.notify(record.organization, :dispute, variables: TicketingNotificationContent.dispute(record, stage: :inquiry, amount_cents: dispute.amount.to_i),
                                                            about: record, occasion: "inquiry", once: true)
  end

  # Makes the organization's money match where the dispute stands: out once
  # Stripe has taken it, and back, all but the fee, when it's won. It goes by
  # the status, not the event, so an inquiry that became a dispute is taken
  # then, whichever of an event or the hourly pass says so first.
  def self.settle!(record, dispute)
    if ChargeDispute.money_taken?(dispute.status)
      opened!(record, dispute.amount.to_i, respond: dispute.status == "needs_response") unless open?(record)
    elsif taken_by_another?(record, dispute)
      nil
    elsif dispute.status == "won"
      won!(record, dispute.amount.to_i) if open?(record) || entry_for(record).nil?
    elsif open?(record)
      give_back!(record)
    end
  end

  # Asks Stripe where every dispute that isn't closed stands
  # (ChargeDisputeRefreshJob), so a missed event never leaves a notice
  # asking for a response that was sent, a won dispute's money out of the
  # balance, or an inquiry that became a dispute not taken. A dispute from
  # before ChargeDispute is found by its order's dispute id or its payment,
  # and recorded.
  def self.refresh_all!
    OrgCashEntry.where(entry_type: "ticket_dispute").where(amount_cents: ...0).includes(:source).find_each do |entry|
      record = entry.source
      next if record.nil? || ChargeDispute.exists?(source: record)

      dispute = at_stripe(record)
      next unless dispute

      ChargeDispute.record!(record, dispute)
      settle!(record, dispute)
    rescue Stripe::StripeError => e
      Rails.logger.warn("[TicketDispute] couldn't find the dispute for #{entry.source_type} #{entry.source_id}: #{e.message}")
    end
    ChargeDispute.still_open.includes(:source).find_each do |row|
      dispute = Stripe::Dispute.retrieve(row.stripe_dispute_id)
      ChargeDispute.record!(row.source, dispute)
      settle!(row.source, dispute)
    rescue Stripe::StripeError => e
      Rails.logger.warn("[TicketDispute] couldn't read dispute #{row.stripe_dispute_id}: #{e.message}")
    end
  end

  # The Stripe dispute on something bought: by the id an order kept, or the
  # newest on its payment.
  def self.at_stripe(record)
    id = record.stripe_dispute_id.presence if record.is_a?(TicketOrder)
    return Stripe::Dispute.retrieve(id) if id

    intent = case record
    when TicketOrder then record.payment_intent_id
    when CourseRegistration, Invoice, ContractPayment then record.stripe_payment_intent_id
    else record.try(:ticket_purchase)&.stripe_payment_intent_id
    end
    intent.present? ? Stripe::Dispute.list(payment_intent: intent, limit: 1).data.first : nil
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
    # A later payment on a season or pass paid over time: the dispute
    # belongs to what it paid for.
    seat_payment = purchase.nil? && find.call(TicketPlanPayment.joins(:ticket_payment_plan).where(ticket_payment_plans: { kind: "over_time", subject_type: "TicketPurchase" }))
    purchase = seat_payment.plan.subject if seat_payment
    return purchase.primary_order if seat_payment && purchase&.primary_order

    record = purchase && (purchase.ticket_pass_holdings.first || purchase.ticket_memberships.first || purchase.ticket_donations.first)
    record ||= find.call(CourseRegistration)
    # An invoice and a contract payment keep the payment, not the charge.
    record || (payment_intent && (ContractPayment.where(stripe_payment_intent_id: payment_intent).order(:id).first ||
                                  Invoice.where(stripe_payment_intent_id: payment_intent).order(:id).first))
  end

  # `respond: false` is a dispute first heard of after the time to respond.
  def self.opened!(record, amount_cents, respond: true)
    take!(record, amount_cents + STRIPE_FEE_CENTS, memo: memo(record))
    TicketingNotifier.notify(record.organization, :dispute, variables: TicketingNotificationContent.dispute(record, stage: :opened, amount_cents: amount_cents, respond: respond),
                                                            about: record, occasion: "opened", once: true)
  end

  # The amount comes back and the fee stays out, on the day it was taken.
  def self.won!(record, amount_cents)
    take!(record, STRIPE_FEE_CENTS, memo: "Stripe's fee: #{memo(record).downcase_first}", at: entry_for(record)&.occurred_at || Time.current)
    TicketingNotifier.notify(record.organization, :dispute, variables: TicketingNotificationContent.dispute(record, stage: :won, amount_cents: amount_cents),
                                                            about: record, occasion: "won", once: true)
  end

  # What should never have been taken (an inquiry charged before 2026-12-16),
  # fee and all. Nothing is sent: no dispute was won.
  def self.give_back!(record)
    OrgCashEntry.transaction do
      OrgCashEntry.unpost!(source: record, entry_type: "ticket_dispute")
      LedgerPosting.unpost!(source: record, kind: "dispute")
    end
  end

  # What's out of the balance for a dispute, restated. Both ledgers together:
  # settle! goes by the cash entry, so one can't be left without the other.
  def self.take!(record, cents, memo:, at: Time.current)
    organization = record.organization
    OrgCashEntry.transaction do
      OrgCashEntry.post!(organization: organization, entry_type: "ticket_dispute", amount_cents: -cents,
                         source: record, description: memo, occurred_at: at)
      LedgerPosting.post!(organization: organization, source: record, kind: "dispute",
                          entry_date: at.to_date, cash_date: at.to_date, memo: memo,
                          lines: [
                            { account: :cocoscout_balance, amount_cents: -cents },
                            { account: :other_expenses, amount_cents: cents, **dims(record) }
                          ])
    end
  end

  # The disputed amount is out of the balance. Once it's won only the fee is.
  def self.open?(record)
    entry = entry_for(record)
    entry.present? && entry.amount_cents < -STRIPE_FEE_CENTS
  end

  def self.entry_for(record)
    OrgCashEntry.find_by(source_type: record.class.polymorphic_name, source_id: record.id, entry_type: "ticket_dispute")
  end

  # Another dispute on the same charge has the money: an inquiry that closes
  # doesn't give that back.
  def self.taken_by_another?(record, dispute)
    ChargeDispute.where(source: record).where.not(stripe_dispute_id: dispute.try(:id)).any?(&:money_taken?)
  end

  def self.memo(record)
    case record
    when TicketOrder then "Disputed ticket charge #{record.code}"
    when TicketPassHolding then "Disputed charge for #{record.ticket_pass.name}"
    when TicketMembership then "Disputed charge for a #{record.level.name} membership"
    when TicketDonation then "Disputed donation"
    when CourseRegistration then "Disputed charge for #{record.course_offering.title}"
    when Invoice then "Disputed payment of invoice #{record.display_number}"
    when ContractPayment then "Disputed contract payment from #{record.contract.contractor_name}"
    end
  end

  # The show and production the loss is counted under in the books.
  def self.dims(record)
    case record
    when TicketOrder then { show: record.ticket_listing.show, production: record.ticket_listing.production }
    when TicketDonation then { show: record.ticket_listing&.show, production: record.production }.compact
    when CourseRegistration then { production: record.course_offering&.production }.compact
    when Invoice then { show: record.show, production: record.production }.compact
    when ContractPayment then { show: record.show, production: record.contract.production }.compact
    else {}
    end
  end

  private_class_method :settle!, :give_back!, :take!, :entry_for, :taken_by_another?, :memo, :dims, :at_stripe
end
