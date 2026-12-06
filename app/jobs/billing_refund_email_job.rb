# frozen_string_literal: true

# Emails the organization's billing contacts when CocoScout gives a bill
# back, in whole or in part: how much is refunded to the card or bank the
# bill was paid from, how much is back as credit, and why (Tim, 2026-12-06:
# a refunded bill had only been mentioned on the bill that replaced it).
# Enqueued once for each give-back (UsageOverbilling, UsageRebill), with the
# amounts of that give-back, so two give-backs on one bill are two emails.
class BillingRefundEmailJob < ApplicationJob
  queue_as :default

  def perform(billing_invoice_id, refund_cents, credit_cents, reason)
    invoice = BillingInvoice.find_by(id: billing_invoice_id)
    return unless invoice && (refund_cents.to_i + credit_cents.to_i).positive?

    invoice.organization.billing_contacts.each do |contact|
      variables = BillingRefundEmailContent.for(invoice, contact.first_name, refund_cents: refund_cents.to_i, credit_cents: credit_cents.to_i, reason: reason)
      AppMailer.with(template_key: "cocoscout_bill_refunded", to: contact.email, variables: variables).send_template.deliver_now
    end
  end
end
