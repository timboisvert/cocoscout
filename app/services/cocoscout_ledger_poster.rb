# frozen_string_literal: true

# Posts CocoScout's own share of every money event to its ledger
# (CocoScoutLedgerEntry), from the record that caused it. The rule is the
# same everywhere: of what a buyer paid, the theater's share is what its cash
# ledger (OrgCashEntry) was credited, and CocoScout's share is the rest;
# what Stripe charged to process it comes out of CocoScout's share.
#
#   TicketOrder          ticket fee (50¢ a ticket), the card processing it
#                        charged, Stripe's processing
#   TicketRefund         the fees that went back to the buyer
#   TicketMembershipRefund  likewise: our 50¢, given back on a full refund
#   CourseRegistration   the course fee, Stripe's processing; on a refund,
#                        the fee that went back
#   ContractPayment      collected online: the processing passed on to the
#                        theater, Stripe's processing (they cancel out)
#   BillingInvoice       a paid Pro or usage bill (a monthly bill carrying Pro
#                        posts its Pro line as Pro, the rest as usage)
#   OrgPayout            a theater paid by hand from CocoScout's bank: the
#                        Stripe money its balance gave up is CocoScout's
#   StripeBalanceTransaction
#                        Stripe's own fees, payouts to CocoScout's bank, the
#                        bank-debit fee on run funding and top-ups, the
#                        processing on a bill, a bill refunded, and lines a
#                        superadmin explained by hand
#
# Idempotent: each call restates the source's entries from scratch.
class CocoScoutLedgerPoster
  TYPES_FOR = {
    "TicketOrder" => %w[ticket_fee ticket_processing processing_cost],
    "TicketPassHolding" => %w[ticket_fee ticket_processing processing_cost ticket_refund],
    "TicketMembership" => %w[ticket_fee ticket_processing processing_cost],
    "TicketDonation" => %w[ticket_fee ticket_processing processing_cost ticket_refund],
    # A payment on a season or pass paid over time, or on a course paid over time.
    "TicketPlanPayment" => %w[ticket_fee ticket_processing processing_cost ticket_refund course_fee course_processing course_refund],
    "TicketRefund" => %w[ticket_refund],
    "TicketMembershipRefund" => %w[ticket_refund],
    "TicketGroupBooking" => %w[ticket_fee],
    "CourseRegistration" => %w[course_fee course_processing processing_cost course_refund],
    "ContractPayment" => %w[contract_processing processing_cost],
    "BillingInvoice" => %w[subscription usage],
    "OrgPayout" => %w[paid_by_hand],
    "CourseInstructorPayFee" => %w[instructor_pay_fee],
    "FollowerEmailBlock" => %w[newsletter_emails],
    "StripeBalanceTransaction" => %w[stripe_fee other_income payout_to_bank added_from_bank funding_cost processing_cost subscription usage explained]
  }.freeze

  # Sources an OrgCashEntry can point at whose CocoScout share depends on it.
  CASH_SOURCES = %w[TicketOrder TicketPassHolding TicketMembership TicketDonation TicketPlanPayment TicketRefund TicketMembershipRefund TicketGroupBooking
                    CourseRegistration ContractPayment OrgPayout CourseInstructorPayFee].freeze

  def self.post_for!(record)
    return if record.nil?

    types = TYPES_FOR[record.class.name]
    return unless types

    wanted = record.destroyed? ? {} : entries_for(record)
    occurred_at = occurred_at_for(record)
    applies_on = applies_on_for(record)
    organization = record.is_a?(StripeBalanceTransaction) ? record.organization : StripeTransactionMatcher.organization_for(record)
    CocoScoutLedgerEntry.transaction do
      types.each do |type|
        CocoScoutLedgerEntry.post!(source: record, entry_type: type, amount_cents: wanted.fetch(type, 0),
                                   occurred_at: occurred_at, organization: organization,
                                   description: description_for(record), applies_on: applies_on)
      end
    end
    # The sales rep's share of our fee, worked out from the same record.
    Sales::CommissionPoster.post_for!(record) unless record.destroyed?
  rescue StandardError => e
    raise if Rails.env.test?

    Rails.logger.error("[CocoScoutLedgerPoster] #{record.class.name} #{record.id}: #{e.class}: #{e.message}")
  end

  # An OrgCashEntry moved: its source's CocoScout share moves with it.
  def self.cash_entry_changed!(entry)
    return unless CASH_SOURCES.include?(entry.source_type)

    record = entry.source_type.constantize.find_by(id: entry.source_id)
    if record
      post_for!(record)
    else
      # The record is gone (a hand payment deleted): so is CocoScout's share of it.
      CocoScoutLedgerEntry.where(source_type: entry.source_type, source_id: entry.source_id).destroy_all
    end
  end

  def self.entries_for(record)
    case record
    when TicketOrder then ticket_order(record)
    when TicketPassHolding then pass_holding(record)
    when TicketMembership then membership(record)
    when TicketDonation then donation(record)
    when TicketPlanPayment then plan_payment(record)
    when TicketRefund then ticket_refund(record)
    when TicketMembershipRefund then membership_refund(record)
    when TicketGroupBooking then group_booking(record)
    when CourseRegistration then course_registration(record)
    when ContractPayment then contract_payment(record)
    when BillingInvoice then billing_invoice(record)
    when OrgPayout then org_payout(record)
    when CourseInstructorPayFee then instructor_pay_fee(record)
    when FollowerEmailBlock then email_pack(record)
    when StripeBalanceTransaction then stripe_line(record)
    else {}
    end
  end

  def self.cash(record, type)
    OrgCashEntry.find_by(source_type: record.class.polymorphic_name, source_id: record.id, entry_type: type)&.amount_cents
  end

  # The theater was credited its net; the rest of what the buyer paid is
  # ours: the 50¢ a ticket, and the processing (charged to the buyer, or
  # taken from the theater's net when it absorbs the fees).
  def self.ticket_order(order)
    return {} if order.exchanged_from_id || order.money_path != "cocoscout"

    credit = cash(order, "ticket_sale")
    return {} if credit.nil?

    { "ticket_fee" => order.platform_fee_cents.to_i,
      "ticket_processing" => order.total_cents.to_i - credit - order.platform_fee_cents.to_i,
      "processing_cost" => -order.stripe_fee_cents.to_i }
  end

  # A group's block paid on its invoice through our pay page: the 50¢ a seat
  # the organization's balance gave up (Ticketing::GroupSales.fee!) is ours.
  def self.group_booking(booking)
    debit = cash(booking, "ticket_sale")
    debit.nil? ? {} : { "ticket_fee" => -debit }
  end

  # A credit pass, like a ticket order: our 50¢ a credit, and the processing.
  def self.pass_holding(holding)
    credit = cash(holding, "pass_sale")
    # Paid over time, its fees came in with each payment (plan_payment);
    # refunded, what we gave back is still the pass's.
    return { "ticket_refund" => -(holding.refunded_cents.to_i - holding.refund_org_debit_cents.to_i) } if credit.nil? && cash(holding, "pass_refund")
    return {} if credit.nil?

    { "ticket_fee" => holding.platform_fee_cents.to_i,
      "ticket_processing" => holding.total_cents.to_i - credit - holding.platform_fee_cents.to_i,
      "processing_cost" => -holding.stripe_fee_cents.to_i,
      # Refunded: the buyer got back more than the organization gave up.
      "ticket_refund" => -(holding.refunded_cents.to_i - holding.refund_org_debit_cents.to_i) }
  end

  # A membership (advanced ticketing D4): our 50¢, and the processing.
  def self.membership(membership)
    credit = cash(membership, "membership_sale")
    return {} if credit.nil?

    { "ticket_fee" => membership.platform_fee_cents.to_i,
      "ticket_processing" => membership.total_cents.to_i - credit - membership.platform_fee_cents.to_i,
      "processing_cost" => -membership.stripe_fee_cents.to_i }
  end

  # One payment on a season or a multi-show pass paid over time
  # (Ticketing::SeatPayments): its share of the 50 cents per ticket, the 50
  # cents a later payment adds, and its own processing. When the plan
  # wasn't paid off and the money went back, the buyer got back more than
  # the organization gave up: our 50 cents.
  def self.plan_payment(payment)
    return course_plan_payment(payment) if payment.plan.kind == CoursePaymentPlans::KIND

    credit = cash(payment, "seat_payment")
    return {} if credit.nil?

    # The payment's own processing, which is what it was charged less the
    # credit and our 50 cents, and stays that when part of the payment goes
    # back for a canceled date (Ticketing::SeatPayments::DateCanceled).
    { "ticket_fee" => payment.platform_fee_cents.to_i,
      "ticket_processing" => payment.processing_cents.to_i,
      "processing_cost" => -payment.stripe_fee_cents.to_i,
      "ticket_refund" => -(payment.ended_refund_cents.to_i - payment.ended_org_debit_cents.to_i) }
  end

  # A donation counts as one paid ticket (Tim, 2026-12-08): our 50¢, and the
  # processing, taken from the gift or covered by whoever gave it. Refunded,
  # the donor got back more than the organization gave up: our 50¢.
  def self.donation(donation)
    credit = cash(donation, "donation")
    return {} if credit.nil?

    { "ticket_fee" => donation.platform_fee_cents.to_i,
      "ticket_processing" => donation.total_cents.to_i - credit - donation.platform_fee_cents.to_i,
      "processing_cost" => -donation.stripe_fee_cents.to_i,
      "ticket_refund" => -(donation.refunded_cents.to_i - donation.refund_org_debit_cents.to_i) }
  end

  # The buyer got back more than the theater gave up: the difference is the
  # fees we returned (our 50¢ and, unless the theater kept them, processing).
  def self.ticket_refund(refund)
    debit = cash(refund, "ticket_refund")
    return {} if debit.nil?

    { "ticket_refund" => -(refund.amount_cents.to_i + debit) }
  end

  # The member got back more than the organization gave up: our 50¢, on the
  # refund that gives back the rest (Ticketing::MembershipRefunds).
  def self.membership_refund(refund)
    debit = cash(refund, "membership_refund")
    return {} if debit.nil?

    { "ticket_refund" => -(refund.amount_cents.to_i + debit) }
  end

  # One payment of a course paid over time (CoursePaymentPlans): our fee
  # and the processing on that payment; refunded, our fee given back.
  def self.course_plan_payment(payment)
    credit = cash(payment, "course_registration")
    return {} if credit.nil?

    entries = { "course_fee" => payment.platform_fee_cents.to_i,
                "course_processing" => payment.total_cents.to_i - credit - payment.platform_fee_cents.to_i,
                "processing_cost" => -payment.stripe_fee_cents.to_i }
    if (back = cash(payment, "refund"))
      entries["course_refund"] = -(payment.refunded_cents.to_i + back)
    end
    entries
  end

  def self.course_registration(registration)
    credit = cash(registration, "course_registration")
    return {} if credit.nil?

    # What the student paid, fees on top included; the rest after the
    # organization's credit is ours. Priced like a ticket, that is our 50
    # cents and the processing; before 2026-12 it was one 10% fee.
    paid = registration.total_cents
    ours = paid - credit
    entries = if registration.ticket_fees?
      { "course_fee" => registration.platform_fee_cents.to_i, "course_processing" => ours - registration.platform_fee_cents.to_i }
    else
      { "course_fee" => ours }
    end
    entries["processing_cost"] = -registration.stripe_fee_cents.to_i
    if (back = cash(registration, "refund"))
      # What the student got back, less what the organization's balance gave
      # up for it: our fee, given back.
      entries["course_refund"] = -((registration.refunded_cents || paid) + back)
    end
    entries
  end

  def self.contract_payment(payment)
    credit = cash(payment, "contract_payment")
    return {} if credit.nil?

    { "contract_processing" => payment.amount_cents - credit, "processing_cost" => -payment.stripe_fee_cents.to_i }
  end

  def self.billing_invoice(invoice)
    return {} unless invoice.status == "paid"

    return { "subscription" => invoice.amount_paid_cents.to_i } unless invoice.kind == "usage"

    # The one monthly bill carries Pro beside the usage: Pro is Pro income.
    pro = [ invoice.pro_plan_cents, invoice.amount_paid_cents.to_i ].min
    { "subscription" => pro, "usage" => invoice.amount_paid_cents.to_i - pro }
  end

  # A pack of emails paid by card when it was bought (Newsletters, step 3):
  # all of it is CocoScout's, and given back it is gone. One on the monthly
  # bill is counted with the bill.
  def self.email_pack(block)
    return {} unless block.card? && block.stripe_payment_intent_id.present? && !block.refunded?

    { "newsletter_emails" => block.price_cents }
  end

  # What a Producer organization's balance gave up for CocoScout paying one
  # of its instructors: all of it is ours.
  def self.instructor_pay_fee(fee)
    debit = cash(fee, "instructor_pay_fee")
    debit.nil? ? {} : { "instructor_pay_fee" => -debit }
  end

  # CocoScout paid the theater from its own bank; the money the theater's
  # balance gave up stays in Stripe, and it's CocoScout's.
  def self.org_payout(payout)
    debit = cash(payout, "adjustment")
    debit.nil? ? {} : { "paid_by_hand" => -debit }
  end

  # A bill given back: the income it brought, taken back, under that org. A
  # monthly bill given back whole gives back its Pro as Pro and the rest as
  # usage, the way the bill brought them in.
  def self.billing_refund(row)
    bill = row.matched
    return { "subscription" => row.amount_cents } unless bill.try(:kind) == "usage"

    pro = bill.given_back_in_full? ? [ bill.pro_plan_cents, bill.amount_paid_cents.to_i, -row.amount_cents ].min : 0
    { "subscription" => -pro, "usage" => row.amount_cents + pro }
  end

  def self.stripe_line(row)
    entries = case row.category
    when "stripe_fee" then { "stripe_fee" => row.net_cents }
    when "other_income" then { "other_income" => row.net_cents }
    when "payout_to_bank" then { "payout_to_bank" => row.net_cents }
    when "added_from_bank" then { "added_from_bank" => row.net_cents }
    # Charges whose record keeps no Stripe fee: what Stripe took is ours to bear.
    when "run_funding", "top_up" then { "funding_cost" => -row.fee_cents }
    when "billing", "email_pack" then { "processing_cost" => -row.fee_cents }
    # A bill given back: the income it brought, taken back, under that org.
    when "billing_refund" then billing_refund(row)
    else {}
    end
    return entries unless row.match_status == "explained"

    # Explained by hand: a line nothing explained counts whole; a line whose
    # amount disagreed with its record counts only the difference (the record
    # already posts its own amount).
    explained = row.matched_id && row.expected_cents ? row.amount_cents - row.expected_cents : row.net_cents
    entries.merge("explained" => explained)
  end

  def self.occurred_at_for(record)
    case record
    when TicketOrder, TicketPassHolding, TicketMembership, TicketDonation, TicketPlanPayment then record.paid_at || record.created_at
    when CourseRegistration then record.paid_at || record.registered_at || record.created_at
    when ContractPayment then record.paid_date&.in_time_zone || record.updated_at
    # A bill is earned in the month it covers, not the day it's paid.
    when BillingInvoice then record.earned_at
    when FollowerEmailBlock then record.created_at
    # So is the processing Stripe took to collect it, and a refund of it.
    when StripeBalanceTransaction
      fee_period_end(record) || (record.matched.earned_at if record.category.in?(%w[billing billing_refund]) && record.matched.is_a?(BillingInvoice)) || record.occurred_at
    else record.created_at
    end || Time.current
  end

  # Sales whose money is for a day of their own, not the day they were paid.
  DATED_SOURCES = %w[TicketOrder TicketRefund TicketGroupBooking TicketDonation TicketMembership TicketMembershipRefund CourseRegistration].freeze

  # The day a sale's money is for, which Finances counts it by (Tim,
  # 2026-12-20): a ticket's show (its processing and any refund go with it),
  # a donation's show when it came with one, a membership's start, a course's
  # first session. nil for everything else, which is for the day it happened
  # (a bill's occurred_at is already the month it covers; a multi-show pass
  # starts when it's purchased).
  def self.applies_on_for(record)
    case record
    when TicketOrder, TicketGroupBooking then show_day(record.ticket_listing&.show)
    when TicketRefund then show_day(record.ticket_order&.ticket_listing&.show)
    when TicketDonation then show_day((record.ticket_listing || record.ticket_order&.ticket_listing)&.show)
    when TicketMembership then record.starts_on
    when TicketMembershipRefund then record.ticket_membership&.starts_on
    when CourseRegistration then show_day(record.course_offering&.sessions&.first)
    end
  end

  # The show's own date, where it is: a 9 PM show on November 30 is November's.
  def self.show_day(show)
    return nil unless show&.date_and_time

    zone = show.production&.organization&.time_zone.presence || Time.zone.name
    show.date_and_time.in_time_zone(zone).to_date
  end

  # Stripe charges its monthly fees (Connect's active accounts and payouts,
  # Billing) in the first days of the next month, naming the month in the
  # line: "Connect (2026-10-01 - 2026-10-31): Active Accounts". They're that
  # month's cost, so they're dated to its last day.
  def self.fee_period_end(row)
    return nil unless row.category == "stripe_fee"

    dates = row.description.to_s.scan(/\d{4}-\d{2}-\d{2}/).filter_map { |text| Date.iso8601(text) rescue nil }
    return nil if dates.size < 2

    dates.max.in_time_zone.change(hour: 12)
  end

  def self.description_for(record)
    case record
    when TicketOrder then "Ticket order #{record.code}"
    when TicketPassHolding then "Pass #{record.ticket_pass.name} ##{record.id}"
    when TicketMembership then "Membership #{record.level.name} ##{record.id}"
    when TicketDonation then "Donation ##{record.id}, #{record.for_words}"
    when TicketPlanPayment
      what = record.plan.kind == CoursePaymentPlans::KIND ? "a course paid over time" : "a season or pass paid over time"
      "Payment #{record.position} on #{what} (plan ##{record.ticket_payment_plan_id})"
    when TicketRefund then "Ticket refund, order ##{record.ticket_order_id}"
    when TicketMembershipRefund then "Membership refund, membership ##{record.ticket_membership_id}"
    when TicketGroupBooking then "Group tickets, #{record.name}"
    when CourseRegistration then "Course registration ##{record.id}"
    when ContractPayment then "Contract payment ##{record.id}"
    when BillingInvoice then [ record.label, record.number ].compact.join(" ")
    when OrgPayout then "Paid #{record.organization&.name} by hand (payout ##{record.id})"
    when CourseInstructorPayFee then "Paying #{record.person&.name} for #{record.organization&.name}, #{record.month&.strftime('%B %Y')}"
    when FollowerEmailBlock then "#{ActiveSupport::NumberHelper.number_to_delimited(record.emails)} email credits for Newsletters"
    when StripeBalanceTransaction then record.description.presence || record.category_label
    end
  end

  private_class_method :entries_for, :cash, :ticket_order, :pass_holding, :membership, :donation, :plan_payment, :course_plan_payment, :ticket_refund, :membership_refund, :group_booking, :course_registration, :contract_payment,
                       :billing_invoice, :org_payout, :billing_refund, :stripe_line, :occurred_at_for, :fee_period_end, :description_for
end
