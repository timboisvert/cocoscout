# frozen_string_literal: true

# The letter a donor gets when the year is over (1.6, Nonprofits): every
# donation with its date and amount, the organization's tax sentence when
# its receipts carry one, and the signature of whoever signs for it. It
# goes in the organization's frame, with the same letter attached as a PDF.
# Words from the seeded template (TicketingTemplates).
class DonationLetterMailer < ApplicationMailer
  skip_before_action :attach_logo

  # donor: a DonorYear::Donor. to: another address, for "Send me a test".
  def letter(organization, year, donor_key, to: nil)
    donor = DonorYear.new(organization, year).find(donor_key)
    return unless donor && (to || donor.email).present?

    @storefront_organization = organization
    variables = self.class.variables(organization, year, donor)
    attachments["#{organization.name.parameterize}-#{year}-donations.pdf"] = { mime_type: "application/pdf", content: DonationLetterPdf.new(organization, year, donor).render }
    body = ContentTemplateService.render_body("donation_year_end_letter", variables)
    mail(to: to || donor.email, subject: ContentTemplateService.render_subject("donation_year_end_letter", self.class.plain(organization, year, donor)),
         from: email_address_with_name("info@cocoscout.com", "#{organization.name} via CocoScout"),
         reply_to: TicketingProfile.for(organization).support_email.presence) do |format|
      format.html { render html: body.html_safe, layout: "mailer" }
    end
  end

  def self.plain(organization, year, donor)
    status = organization.nonprofit_status
    { first_name: donor.first_name || "friend", organization_name: organization.name, year: year.to_s,
      message: status.letter_message(year), tax_sentence: status.letter_sentence.to_s,
      signer: status.signer_words || organization.name, pdf_attached: "yes" }
  end

  # The same, escaped for the email's body, with the list as a table.
  def self.variables(organization, year, donor)
    plain(organization, year, donor).transform_values { |value| ERB::Util.html_escape(value.to_s) }.merge(donations_table: table_html(donor))
  end

  def self.table_html(donor)
    h = ->(text) { ERB::Util.html_escape(text.to_s) }
    money = ->(cents) { ActiveSupport::NumberHelper.number_to_currency(cents / 100.0) }
    cell = "padding:8px 12px;border-bottom:1px solid #e5e7eb;font-size:14px"
    rows = donor.lines.map do |line|
      %(<tr><td style="#{cell}">#{h.call(line.label)}</td><td style="#{cell};text-align:right;white-space:nowrap">#{line.stated ? money.call(line.cents) : 'No value stated'}</td></tr>)
    end
    total = %(<tr><td style="padding:8px 12px;font-size:14px;font-weight:bold">Total</td><td style="padding:8px 12px;font-size:14px;font-weight:bold;text-align:right">#{money.call(donor.total_cents)}</td></tr>)
    %(<table role="presentation" cellpadding="0" cellspacing="0" style="width:100%;border:1px solid #e5e7eb;border-radius:8px;border-collapse:separate;margin:12px 0">#{rows.join}#{total if donor.stated?}</table>)
  end
end
