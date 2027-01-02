# frozen_string_literal: true

# Emails about a season or a multi-show pass paid over time (the 1.7 plan's
# §7, Ticketing::SeatPayments), in the organization's frame. Words from the
# seeded templates (TicketSeatPaymentTemplates). Every one that comes
# before a payment says again what happens if it isn't paid off, in the
# words the buyer agreed to.
class TicketSeatPaymentMailer < ApplicationMailer
  skip_before_action :attach_logo

  def started(plan)
    first = plan.payments.first
    send_words(plan, TicketSeatPaymentTemplates::STARTED, amount: money(first.total_cents), held_words: held_words(plan))
  end

  def reminder(plan, payment)
    send_words(plan, TicketSeatPaymentTemplates::REMINDER, amount: money(payment.total_cents), due_on: day(payment.due_on), payment_words: payment_words(plan, payment))
  end

  def receipt(plan, payment)
    following = plan.next_payment
    next_words = following ? "The next payment, #{money(following.total_cents)}, is on #{day(following.due_on)}." : ""
    send_words(plan, TicketSeatPaymentTemplates::RECEIPT, amount: money(payment.total_cents), paid_on: day(payment.paid_at.to_date),
               payment_words: payment_words(plan, payment), next_words: next_words, held_words: held_words(plan))
  end

  def failed(plan, payment, last:)
    send_words(plan, last ? TicketSeatPaymentTemplates::FAILED_LAST : TicketSeatPaymentTemplates::FAILED, amount: money(payment.total_cents))
  end

  def waiting(plan, payment)
    send_words(plan, TicketSeatPaymentTemplates::WAITING, amount: money(payment.total_cents))
  end

  def paid_off(plan)
    last = plan.payments.select { |payment| payment.status == "paid" }.max_by(&:paid_at)
    words = if credits?(plan)
      "All of your credits are on your pass now."
    else
      "Your tickets are on their way in another email, and they're in your account too."
    end
    send_words(plan, TicketSeatPaymentTemplates::PAID_OFF, amount: money(last.total_cents), paid_on: day(last.paid_at.to_date), held_words: words)
  end

  def ended(plan)
    send_words(plan, TicketSeatPaymentTemplates::ENDED, ended_words: ended_words(plan))
  end

  private

  def credits?(plan) = Ticketing::SeatPayments.credits?(plan.subject)

  def payment_words(plan, payment) = "payment #{payment.position} of #{plan.payments_count}"

  def held_words(plan)
    if credits?(plan)
      holding = plan.subject.ticket_pass_holdings.first
      "#{holding.credits_here} of your #{holding.credits} credits are on your pass now, and the rest arrive with each payment."
    else
      "Your seats are held, and your tickets arrive with the last payment."
    end
  end

  # What happened, from what was done: the seats released and the money
  # refunded or kept, or a pass left with the credits paid for.
  def ended_words(plan)
    holding = plan.subject.ticket_pass_holdings.first
    if holding && !holding.status.in?(%w[canceled])
      "You keep the #{holding.credits} #{'credit'.pluralize(holding.credits)} you paid for, and the rest won't arrive."
    elsif plan.unpaid == "keep"
      "Your seats were released, and what you paid isn't refunded, as the payments you agreed to said."
    else
      refunded = plan.payments.sum(&:ended_refund_cents)
      "Your seats were released, and #{money(refunded)} is on its way back to your card: what you paid, less card processing. It can take 5 to 10 business days to show."
    end
  end

  def schedule(plan)
    rows = plan.payments.reject { |payment| payment.status == "canceled" }.map do |payment|
      "<li>#{ERB::Util.html_escape(day(payment.due_on))}: #{ERB::Util.html_escape(money(payment.total_cents))}#{payment.status == 'paid' ? ', paid' : ''}</li>"
    end
    "<ul>#{rows.join}</ul>"
  end

  def send_words(plan, key, **more)
    organization = plan.organization
    plain = { first_name: plan.name.to_s.split.first.presence || "there", organization_name: organization.name,
              pass_name: Ticketing::SeatPayments.pass_for(plan.subject)&.name || "your season",
              card: Ticketing::SavedCards.words(plan.patron), last_day: day(plan.last_due_on),
              unpaid_words: plan.consent["unpaid_words"].presence || Ticketing::SeatPayments.unpaid_words(plan),
              account_url: tickets_account_url(org: TicketingProfile.for(organization).slug) }.merge(more)
    escaped = plain.transform_values { |value| ERB::Util.html_escape(value.to_s) }
    @storefront_organization = organization
    @body_html = ContentTemplateService.render_body(key, escaped.merge(schedule: schedule(plan)))
    mail(to: plan.email, subject: ContentTemplateService.render_subject(key, plain),
         from: email_address_with_name("info@cocoscout.com", "#{organization.name} via CocoScout"),
         reply_to: TicketingProfile.for(organization).support_email.presence) do |format|
      format.html { render html: @body_html.html_safe, layout: "mailer" }
    end
  end

  def money(cents) = ActiveSupport::NumberHelper.number_to_currency(cents.to_i / 100.0)
  def day(date) = date.strftime("%B %-d, %Y")
end
