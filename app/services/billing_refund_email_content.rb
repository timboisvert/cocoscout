# frozen_string_literal: true

# What the refund email says about one give-back on a CocoScout bill: the
# money going back to the card or bank the bill was paid from, the credit
# going back to the organization's credit with CocoScout, and why.
class BillingRefundEmailContent
  def self.for(invoice, first_name, refund_cents:, credit_cents:, reason:)
    money = ->(cents) { ActiveSupport::NumberHelper.number_to_currency(cents.to_i / 100.0) }
    url_options = Rails.application.config.action_mailer.default_url_options || { host: "localhost", port: 3000 }
    name = invoice.organization.name
    whose = ERB::Util.html_escape(name.end_with?("s") ? "#{name}'" : "#{name}'s")
    bill = "#{whose} CocoScout bill for <strong>#{ERB::Util.html_escape(invoice.title)}</strong>" \
           "#{" (bill #{ERB::Util.html_escape(invoice.number)})" if invoice.number.present?}"
    refund = "#{money.call(refund_cents)} is refunded to the bank account or card the bill was paid from. It takes 5 to 10 business days to arrive"
    credit = "#{money.call(credit_cents)} is back as credit with CocoScout. It comes off your next bill"
    what = if refund_cents.positive? && credit_cents.positive?
      "CocoScout gave back #{money.call(refund_cents + credit_cents)} of #{bill}. #{refund}. #{credit}."
    elsif refund_cents.positive?
      "CocoScout gave back #{money.call(refund_cents)} of #{bill}. #{refund}."
    else
      "CocoScout gave back #{money.call(credit_cents)} of #{bill}. #{credit}."
    end
    {
      "first_name" => first_name.presence || "there",
      "organization_name" => name,
      "bill_title" => invoice.title,
      "amount" => money.call(refund_cents + credit_cents),
      "what_happened" => what,
      "reason" => reason.to_s,
      "billing_url" => Rails.application.routes.url_helpers.section_manage_organization_url(invoice.organization, section: "billing", **url_options)
    }
  end
end
