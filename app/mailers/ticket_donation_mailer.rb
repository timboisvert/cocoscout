# frozen_string_literal: true

# The thank-you for a donation given by itself (the donation page, the door
# without tickets), in the organization's frame. A donation given with
# tickets rides in their email (TicketOrderMailer#confirmation): one email,
# not two. Words from the seeded templates (TicketingTemplates); the tax
# sentence only when donations to the organization were tax-deductible when
# the gift was given (TicketDonation#tax_receipt), worded for the kind of
# nonprofit it is (NonprofitStatus).
class TicketDonationMailer < ApplicationMailer
  skip_before_action :attach_logo

  def thank_you(donation)
    organization = donation.organization
    @storefront_organization = organization
    variables = self.class.variables(donation)
    body = ContentTemplateService.render_body("ticket_donation_thank_you", variables.transform_values { |value| ERB::Util.html_escape(value.to_s) })
    mail(to: donation.donor_email, subject: ContentTemplateService.render_subject("ticket_donation_thank_you", variables),
         from: email_address_with_name("info@cocoscout.com", "#{organization.name} via CocoScout"),
         reply_to: TicketingProfile.for(organization).support_email.presence) do |format|
      format.html { render html: body.html_safe, layout: "mailer" }
    end
  end

  # What both thank-yous say: the one sent by itself, and the block in a
  # ticket email (ticket_donation_with_tickets).
  def self.variables(donation)
    organization = donation.organization
    sentence = donation.tax_sentence
    { first_name: donation.donor_name.to_s.split.first.presence || "there",
      organization_name: organization.name,
      # Goods and services are named, never priced: their value is the donor's to state.
      amount: (donation.in_kind? ? donation.description.to_s : ActiveSupport::NumberHelper.number_to_currency(donation.total_cents / 100.0)),
      given_on: (donation.paid_at || Time.current).in_time_zone(organization.try(:time_zone).presence || Time.zone).strftime("%B %-d, %Y"),
      for_what: donation.ticket_listing&.display_title.to_s,
      charged_with_tickets: charged_with_tickets(donation),
      tax_receipt: sentence ? "yes" : "",
      tax_sentence: sentence.to_s }
  end

  # "$72.00" when the donation's payment also paid for tickets; else blank.
  def self.charged_with_tickets(donation)
    purchase = donation.ticket_purchase
    return "" unless purchase && purchase.card_cents > donation.total_cents && !donation.cash?

    ActiveSupport::NumberHelper.number_to_currency(purchase.card_cents / 100.0)
  end

  # The block a ticket email carries for a donation given with the tickets.
  def self.with_tickets_html(donation)
    ContentTemplateService.render_body("ticket_donation_with_tickets", variables(donation).transform_values { |value| ERB::Util.html_escape(value.to_s) })
  end
end
