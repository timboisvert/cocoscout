# frozen_string_literal: true

# Emails about a saved-card plan (the 1.7 plan's §7), in the organization's
# frame: the reminder before a renewal, each payment's receipt, a payment
# that failed, and a plan that stopped. Words from the seeded templates.
# Every one has the way to stop.
class TicketPlanMailer < ApplicationMailer
  skip_before_action :attach_logo

  def reminder(plan, payment, price_now_cents)
    rise = price_now_cents > plan.amount_cents
    extra = rise ? "The price is now #{money(price_now_cents)}, up from #{money(plan.amount_cents)}. We won't charge the new price unless you agree to it: renew from your account and your membership carries on." : ""
    send_words(plan, "ticket_plan_reminder", due_on: day(payment.due_on), amount: money(plan.amount_cents), price_change: extra)
  end

  def receipt(plan, payment)
    send_words(plan, plan.monthly? ? "ticket_plan_monthly_receipt" : "ticket_plan_renewal_receipt",
               amount: money(payment.total_cents), paid_on: day(payment.paid_at.to_date), through: day(plan.subject.ends_on), next_on: day(plan.next_due_on))
  end

  def failed(plan, payment, last:)
    send_words(plan, last ? "ticket_plan_failed_last" : "ticket_plan_failed", amount: money(payment.amount_cents), through: day(plan.subject.ends_on))
  end

  def stopped(plan)
    send_words(plan, "ticket_plan_stopped", through: day(plan.subject.ends_on))
  end

  def ended(plan, reason, new_total_cents)
    why = if reason == "price"
      "The price is now #{money(new_total_cents)}, and we only charge a new price when you agree to it."
    else
      "#{plan.subject.level.name} isn't offered right now."
    end
    send_words(plan, "ticket_plan_ended", why: why, through: day(plan.subject.ends_on))
  end

  def not_saved(plan)
    send_words(plan, "ticket_plan_not_saved", through: day(plan.subject.ends_on))
  end

  private

  def send_words(plan, key, **more)
    organization = plan.organization
    variables = { first_name: plan.name.to_s.split.first.presence || "there", organization_name: organization.name, level_name: plan.subject.level.name,
                  card: Ticketing::SavedCards.words(plan.patron), account_url: tickets_account_url(org: TicketingProfile.for(organization).slug) }.merge(more)
    @storefront_organization = organization
    @body_html = ContentTemplateService.render_body(key, variables.transform_values { |value| ERB::Util.html_escape(value.to_s) })
    mail(to: plan.email, subject: ContentTemplateService.render_subject(key, variables),
         from: email_address_with_name("info@cocoscout.com", "#{organization.name} via CocoScout"),
         reply_to: TicketingProfile.for(organization).support_email.presence) do |format|
      format.html { render html: @body_html.html_safe, layout: "mailer" }
    end
  end

  def money(cents) = ActiveSupport::NumberHelper.number_to_currency(cents.to_i / 100.0)
  def day(date) = date.strftime("%B %-d, %Y")
end
