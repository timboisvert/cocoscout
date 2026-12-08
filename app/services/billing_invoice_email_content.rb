# frozen_string_literal: true

# What the bill and receipt emails say about one CocoScout bill.
class BillingInvoiceEmailContent
  def self.for(invoice, first_name)
    money = ->(cents) { ActiveSupport::NumberHelper.number_to_currency(cents.to_i / 100.0) }
    url_options = Rails.application.config.action_mailer.default_url_options || { host: "localhost", port: 3000 }
    # The same lines as the invoice: CocoScout's own count on a usage bill.
    lines = CocoScoutInvoice.document(invoice).items
    replaced = invoice.replaces
    replaces = replaced ? "This bill replaces bill #{replaced.number.presence || "CS-#{replaced.id}"}, which was refunded in full. " : ""
    {
      "first_name" => first_name.presence || "there",
      "organization_name" => invoice.organization.name,
      "bill_title" => invoice.title,
      "amount" => money.call(invoice.status == "paid" ? invoice.amount_paid_cents : invoice.amount_due_cents),
      "paid_on" => invoice.paid_at&.strftime("%B %-d, %Y").to_s,
      "lines" => lines.any? ? "<ul>#{lines.map { |l| "<li>#{ERB::Util.html_escape(l.description)}: #{money.call(l.amount_cents)}</li>" }.join}</ul>" : "",
      "how_paid" => "#{replaces}It's paid automatically from the payment method on file with CocoScout (for usage, the bank account you fund payout runs from) in the next few days. Nothing to do.",
      "invoice_url" => Rails.application.routes.url_helpers.manage_billing_invoice_url(invoice, **url_options),
      "billing_url" => Rails.application.routes.url_helpers.section_manage_organization_url(invoice.organization, section: "billing", **url_options)
    }
  end
end
