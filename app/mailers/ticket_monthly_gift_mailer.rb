# frozen_string_literal: true

# Emails about a monthly donation (Ticketing::MonthlyGiving), in the
# organization's frame: each month's receipt, a charge that failed, and a
# monthly donation that stopped. Words from the seeded templates. Every
# one that can still be charged has the way to stop.
class TicketMonthlyGiftMailer < ApplicationMailer
  skip_before_action :attach_logo

  # One month's gift: the thank-you a donation gets, with when the next
  # one is and how to stop.
  def receipt(plan, donation)
    month = Ticketing::MonthlyGiving.month_of(donation)
    next_on = month ? Ticketing::MonthlyGiving.due_after(plan, month) : plan.next_due_on
    send_words(plan, "ticket_gift_monthly_receipt", **TicketDonationMailer.variables(donation).slice(:amount, :given_on, :tax_receipt, :tax_sentence),
               next_on: day(next_on))
  end

  def failed(plan, payment, last:)
    send_words(plan, last ? "ticket_gift_failed_last" : "ticket_gift_failed", amount: money(payment.amount_cents))
  end

  def stopped(plan)
    send_words(plan, "ticket_gift_stopped", amount: money(plan.amount_cents))
  end

  # The organization stopped taking donations.
  def ended(plan)
    send_words(plan, "ticket_gift_ended", amount: money(plan.amount_cents))
  end

  def not_saved(plan)
    send_words(plan, "ticket_gift_not_saved", amount: money(plan.amount_cents))
  end

  private

  def send_words(plan, key, **more)
    organization = plan.organization
    slug = TicketingProfile.for(organization).slug
    variables = { first_name: plan.name.to_s.split.first.presence || "there", organization_name: organization.name,
                  card: Ticketing::SavedCards.words(plan.patron), stop_url: tickets_monthly_donation_url(token: plan.token),
                  account_url: tickets_account_url(org: slug), give_url: tickets_give_url(org: slug) }.merge(more)
    @storefront_organization = organization
    @body_html = ContentTemplateService.render_body(key, variables.transform_values { |value| ERB::Util.html_escape(value.to_s) })
    mail(to: plan.email, subject: ContentTemplateService.render_subject(key, variables),
         from: email_address_with_name("info@cocoscout.com", "#{organization.name} via CocoScout"),
         reply_to: TicketingProfile.for(organization).support_email.presence) do |format|
      format.html { render html: @body_html.html_safe, layout: "mailer" }
    end
  end

  def money(cents) = Ticketing::MonthlyGiving.money(cents.to_i)
  def day(date) = date.strftime("%B %-d, %Y")
end
