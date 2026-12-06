# frozen_string_literal: true

# Bills a month's usage again when its bill charged too little: the old bill
# is given back in full (its money refunded to the card or bank it was paid
# from, and any credit it used returned to the organization's credit), then
# the month is issued as one new bill, counted by UsageRules as it stands,
# and charged to the payment method on file. The organization ends up with
# one bill for the month, and its credit comes off the new one.
#
# Made for November 2026 (Tim, 2026-12-06): the first bills by payment left
# out everyone October's bill had counted, though Stripe charged CocoScout
# for them in November too. Stars & Garters was billed for 26 of the 68
# people it paid.
#
#   UsageRebill.plan(organization, month)   what would happen; reads only
#   UsageRebill.run!(organization, month)   refunds, bills, and charges
#
# The order keeps a failure harmless. The new bill is drafted, given its
# lines, and checked against the plan before any money moves; only then is
# the old bill given back, and the new one finalized and charged. Run again
# after a failure, it picks up the draft it left; a month already billed
# again is refused.
class UsageRebill
  class NotPossible < StandardError; end

  Plan = Data.define(:organization, :month, :old_bill, :draft, :refund_cents, :credit_cents, :staff, :others, :total_cents) do
    def old_total_cents = refund_cents + credit_cents
    def more_cents = total_cents - old_total_cents
    # What the new bill takes in money, once the returned credit comes off it.
    def charge_cents = [ total_cents - credit_cents, 0 ].max
  end

  def self.plan(organization, month)
    month = month.to_date.beginning_of_month
    raise NotPossible, "Only a month billed by payment (November 2026 on) can be billed again." unless UsageRules.by_payment?(month)
    raise NotPossible, "#{organization.name} has no payment details with CocoScout." if organization.stripe_customer_id.blank?

    bills = organization.billing_invoices.where(kind: "usage").where.not(status: "void").order(:id).select { |bill| bill.covered_month == month }
    old = bills.first
    raise NotPossible, "#{organization.name} has no usage bill for #{month.strftime('%B %Y')}." unless old

    # Besides the old bill: a draft this left behind, or a bill already issued.
    others = bills.drop(1).reject(&:given_back_in_full?)
    draft = others.find { |bill| bill.status == "draft" }
    issued = others - [ draft ]
    if issued.any?
      bill = issued.first
      raise NotPossible, "#{month.strftime('%B %Y')} #{old.given_back_in_full? ? 'was already billed again' : 'has a second bill'}: bill #{bill.number.presence || bill.stripe_invoice_id} (#{bill.status})."
    end
    raise NotPossible, "Bill #{old.number} is #{old.status}, not paid. A bill is given back once its money has landed." unless old.status == "paid"
    if (old.credit_notes_cents + old.balance_credited_cents).positive? && !old.given_back_in_full?
      raise NotPossible, "Bill #{old.number} was already given back in part. It needs sorting out by hand."
    end

    staff = UsageRules.staff(month, organization: organization).fetch(organization.id, {}).size
    people = UsageRules.performers(month, organization: organization).fetch(organization.id, {}).size
    total = staff * StaffBillingService::PER_ACTIVE_STAFF_CENTS + people * PerformerBillingService::PER_ACTIVE_PERFORMER_CENTS +
            UsageRules.fees_cents(organization, month)
    Plan.new(organization: organization, month: month, old_bill: old, draft: draft, refund_cents: old.amount_paid_cents.to_i,
             credit_cents: old.balance_applied_cents.to_i, staff: staff, others: people, total_cents: total)
  end

  def self.run!(organization, month)
    plan = plan(organization, month)
    old = plan.old_bill
    unless old.given_back_in_full? || plan.more_cents.positive?
      raise NotPossible, "Bill #{old.number} already charged #{dollars(plan.old_total_cents)}, and #{plan.month.strftime('%B %Y')} comes to #{dollars(plan.total_cents)}. Nothing to bill again."
    end

    # The new bill charges the people recorded for the month, so they must
    # be the people the plan counted.
    UsageRebuild.run!(plan.month, post: true, remove: false)
    recorded = [ StaffActivation, PerformerActivation ].map { |model| model.where(organization: organization).for_month(plan.month).count }
    unless recorded == [ plan.staff, plan.others ]
      raise NotPossible, "#{plan.month.strftime('%B %Y')} has #{recorded[0]} staff and #{recorded[1]} others recorded, and the rule counts #{plan.staff} and #{plan.others}. Rebuild the month first."
    end

    # And there must be something to charge the new bill to.
    payment_method = payment_method_for(organization)
    raise NotPossible, "#{organization.name} has no payment method on file to charge the new bill to." if payment_method.blank?

    # No money moves until the new bill is drafted and adds up to the plan.
    record = draft!(plan, payment_method)
    give_back!(plan) unless old.given_back_in_full?
    bill = charge!(record)
    { refunded_cents: plan.refund_cents, credit_returned_cents: plan.credit_cents, old_bill: old.number, new_bill: bill.number,
      new_bill_cents: bill.lines.sum { |line| line["amount_cents"].to_i }, charged_cents: bill.amount_due_cents, status: bill.status_label }
  end

  # The month again, as one draft bill with its lines, the way every usage
  # bill gets them (UsageInvoiceCorrection), adding up to the plan.
  def self.draft!(plan, payment_method)
    organization = plan.organization
    old = plan.old_bill
    record = plan.draft || begin
      invoice = Stripe::Invoice.create(
        { customer: organization.stripe_customer_id, collection_method: "charge_automatically", auto_advance: false,
          pending_invoice_items_behavior: "exclude", default_payment_method: payment_method,
          description: "#{plan.month.strftime('%B %Y')}, corrected. This bill replaces bill #{old.number}, which was refunded in full.",
          metadata: { kind: BillingInvoiceSync::REBILL_KIND, month: plan.month.iso8601, organization_id: organization.id, replaces: old.stripe_invoice_id } },
        { idempotency_key: "usage-rebill-bill-#{old.stripe_invoice_id}" }
      )
      BillingInvoiceSync.sync!(invoice, organization: organization)
    end
    record = BillingInvoiceSync.sync!(Stripe::Invoice.retrieve(record.stripe_invoice_id), organization: organization)
    if record.lines.empty?
      UsageInvoiceCorrection.apply!(record, replacing: true)
      record = BillingInvoiceSync.sync!(Stripe::Invoice.retrieve(record.stripe_invoice_id), organization: organization)
    end
    on_draft = record.lines.sum { |line| line["amount_cents"].to_i }
    return record if record.status == "draft" && on_draft == plan.total_cents

    raise NotPossible, "The draft for #{plan.month.strftime('%B %Y')} (#{record.stripe_invoice_id}, #{record.status}) comes to #{dollars(on_draft)}, " \
                       "not the #{dollars(plan.total_cents)} the month comes to. Nothing was refunded or charged. Delete the draft and run this again."
  end

  # The old bill, given back whole in one credit note: what was paid in
  # money goes back to the card or bank, what was paid with credit goes back
  # to the organization's credit (and comes off the new bill).
  def self.give_back!(plan)
    old = plan.old_bill
    words = "#{plan.month.strftime('%B %Y')} is billed again in full; this bill is given back"
    params = {
      invoice: old.stripe_invoice_id,
      lines: [ { type: "custom_line_item", description: words, quantity: 1, unit_amount: plan.old_total_cents } ],
      memo: "#{words}. It left out people you paid that month, so a corrected bill replaces it.",
      metadata: { kind: BillingInvoiceSync::REBILL_KIND, month: plan.month.iso8601 }
    }
    params[:refund_amount] = plan.refund_cents if plan.refund_cents.positive?
    params[:credit_amount] = plan.credit_cents if plan.credit_cents.positive?
    Stripe::CreditNote.create(params, { idempotency_key: "usage-rebill-give-back-#{old.stripe_invoice_id}" })
    old.increment!(:credit_notes_cents, plan.old_total_cents)
    BillingRefundEmailJob.perform_later(old.id, plan.refund_cents, plan.credit_cents,
                                        "The bill left out people you paid in #{plan.month.strftime('%B %Y')}, so a corrected bill for the month replaces it. " \
                                        "The corrected bill comes in its own email.")
  end

  # The drafted bill, finalized (the returned credit comes off it here) and
  # charged to the payment method on file.
  def self.charge!(record)
    invoice = Stripe::Invoice.finalize_invoice(record.stripe_invoice_id, { auto_advance: true })
    begin
      Stripe::Invoice.pay(invoice.id) if invoice.status == "open"
    rescue Stripe::StripeError => e
      # The bill stays open and is tried again; the organization is emailed
      # that the payment failed, as for any bill.
      Rails.logger.warn("[UsageRebill] bill #{invoice.id} not paid yet: #{e.message}")
    end
    BillingInvoiceSync.sync!(Stripe::Invoice.retrieve({ id: invoice.id, expand: [ "payments" ] }), organization: record.organization)
  end

  # What the organization's bills are charged to: its default with us, else
  # the one its monthly bill uses.
  def self.payment_method_for(organization)
    id = ->(value) { value.respond_to?(:id) ? value.id : value.presence }
    method = id.call(Stripe::Customer.retrieve(organization.stripe_customer_id).invoice_settings&.default_payment_method)
    if method.blank? && organization.staffing_subscription_id.present?
      method = id.call(Stripe::Subscription.retrieve(organization.staffing_subscription_id).default_payment_method)
    end
    method
  end

  def self.dollars(cents) = ActiveSupport::NumberHelper.number_to_currency(cents / 100.0)

  private_class_method :draft!, :give_back!, :charge!, :payment_method_for, :dollars
end
