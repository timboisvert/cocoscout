# frozen_string_literal: true

# A gift certificate's recipient hears what it's worth, what it's good for
# and how to spend it, from the ticket_gift_certificate_issued template.
class TicketGiftCertificateMailer < ApplicationMailer
  TEMPLATE = "ticket_gift_certificate_issued"

  skip_before_action :attach_logo

  # The email as it will arrive, for the send preview and the send itself.
  # One the organization issued (1.7) says what it's worth, in an amount or
  # in tickets, and what its front says: PROMOTIONAL and any expiry date.
  def self.rendered(certificate)
    organization = certificate.organization
    profile = TicketingProfile.for(organization)
    template = certificate.promotional? ? GiftCertificateTemplates::ISSUED : TEMPLATE
    GiftCertificateTemplates.ensure!(keys: [ template ]) if certificate.promotional?
    variables = {
      first_name: certificate.recipient_name.to_s.split.first.presence || "there",
      organization_name: organization.name,
      amount: ActiveSupport::NumberHelper.number_to_currency(certificate.amount_cents / 100.0),
      worth: certificate.worth_words,
      front: certificate.front_words.join(" · "),
      how_it_works: how_it_works(certificate),
      code: certificate.code,
      good_for: certificate.scope == "any" ? "any show #{organization.name} sells tickets to" : certificate.good_for_words,
      box_office_url: Rails.application.routes.url_helpers.tickets_box_office_url(org: profile.slug, **ActionMailer::Base.default_url_options)
    }
    {
      subject: ContentTemplateService.render_subject(template, variables),
      body: ContentTemplateService.render_body(template, variables.transform_values { |value| ERB::Util.html_escape(value.to_s) }),
      reply_to: profile.support_email.presence
    }
  end

  def self.how_it_works(certificate)
    if certificate.in_tickets?
      count = certificate.tickets_count
      "It brings #{count == 1 ? 'one ticket' : "#{count} tickets"} to $0.00, and any it doesn't use stay on the code for next time."
    else
      "It comes off the price of your tickets, and anything left stays on the code for next time."
    end
  end

  def issued(certificate)
    organization = certificate.organization
    @storefront_organization = organization
    rendered = self.class.rendered(certificate)
    @body_html = rendered[:body]
    mail(to: certificate.recipient_email, subject: rendered[:subject],
         from: email_address_with_name("info@cocoscout.com", "#{organization.name} via CocoScout"),
         reply_to: rendered[:reply_to]) do |format|
      format.html { render html: @body_html.html_safe, layout: "mailer" }
    end
  end
end
