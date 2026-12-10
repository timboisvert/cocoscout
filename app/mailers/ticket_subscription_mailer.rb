# frozen_string_literal: true

# Subscription emails in the organization's frame: welcome (the seats and
# dates) and the invitation to renew. Words from the seeded templates.
class TicketSubscriptionMailer < ApplicationMailer
  skip_before_action :attach_logo

  # A subscriber who chooses their dates has no seats to name yet: they are
  # told to choose them.
  def welcome(subscription)
    key = subscription.chooses_dates? ? "ticket_subscription_welcome_choose" : "ticket_subscription_welcome"
    deliver(subscription, **render_words(key, variables(subscription)))
  end

  def renewal(subscription)
    key = subscription.chooses_dates? ? "ticket_subscription_renewal_choose" : "ticket_subscription_renewal"
    deliver(subscription, **render_words(key, variables(subscription).merge(renewal_variables(subscription))))
  end

  # The box office answered a request: other seats are held now.
  def seats_changed(subscription)
    deliver(subscription, **render_words("ticket_subscription_seats_changed", variables(subscription).merge(renewal_variables(subscription))))
  end

  private

  def variables(subscription)
    pass = subscription.ticket_pass
    shows = subscription.chooses_dates? ? pass.coverages.size : (subscription.series ? subscription.series.pass_shows.size : pass.pass_shows.size)
    { first_name: subscription.first_name, organization_name: subscription.organization.name, pass_name: pass.name,
      seats: subscription.seat_labels.to_sentence, show_count: shows.to_s,
      seat_count: "#{subscription.quantity} #{'seat'.pluralize(subscription.quantity)}", zone_name: subscription.zone_name.to_s,
      subscription_url: tickets_subscription_url(token: subscription.token) }
  end

  def renewal_variables(subscription)
    pass = subscription.renewal_pass
    { new_pass_name: pass&.name.to_s, closes_on: pass&.renewal_closes_at&.strftime("%B %-d, %Y").to_s, series_name: subscription.renewal_series&.name.to_s }
  end

  def render_words(key, variables)
    { subject: ContentTemplateService.render_subject(key, variables),
      body_html: ContentTemplateService.render_body(key, variables.transform_values { |value| ERB::Util.html_escape(value.to_s) }) }
  end

  def deliver(subscription, subject:, body_html:)
    organization = subscription.organization
    @storefront_organization = organization
    @body_html = body_html
    mail(to: subscription.buyer_email, subject: subject, from: email_address_with_name("info@cocoscout.com", "#{organization.name} via CocoScout"),
         reply_to: TicketingProfile.for(organization).support_email.presence) do |format|
      format.html { render html: @body_html.html_safe, layout: "mailer" }
    end
  end
end
