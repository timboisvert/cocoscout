# frozen_string_literal: true

# The stipend notices (StipendTemplates), as notifications in the Pay group.
# The person paid hears that a stipend was set up, that a report is
# requested (and, once, a reminder), and that one was sent back; the organization's chosen people
# (Money settings → Notifications) hear that a report is waiting on approval
# and that stipends joined the payout run. Never from a person.
class StipendNotices
  class << self
    def started(stipend)
      first = stipend.payments.pay.order(:pay_on).first
      deliver_to_person(stipend, "stipend_started", {
        title: stipend.title,
        terms: stipend.terms_words,
        work: stipend.work_description.presence,
        first_payment: first ? "#{first.pay_on.strftime('%B %-d, %Y')}, for #{first.period_words}" : "on its first pay day",
        report_line: report_line(stipend),
        my_payments_link: url_helpers.my_payments_url(**url_options)
      }.compact, path: url_helpers.my_payments_path)
    end

    def report_requested(payment) = deliver_report_request(payment, "stipend_report_requested")

    # Once, a few days after a report was requested or sent back and still
    # isn't sent (StipendPayment#report_reminder_due?).
    def report_reminder(payment) = deliver_report_request(payment, "stipend_report_reminder")

    def report_returned(payment)
      stipend = payment.stipend
      deliver_to_person(stipend, "stipend_report_returned", {
        title: stipend.title, period: payment.period_words, return_note: payment.return_note.presence,
        report_link: url_helpers.my_stipend_report_url(payment, **url_options)
      }.compact, path: url_helpers.my_stipend_report_path(payment))
    end

    def report_sent(payment)
      stipend = payment.stipend
      return unless stipend.approval_applies?

      deliver_to_managers(stipend.organization, "stipend_report_sent", {
        person_name: payment.person.name, title: stipend.title, period: payment.period_words,
        amount: money(payment.amount_cents), report: ERB::Util.html_escape(payment.report_note.to_s),
        stipend_link: url_helpers.manage_staffing_stipend_url(stipend, **url_options)
      }, path: url_helpers.manage_staffing_stipend_path(stipend))
    end

    def on_run(payments)
      payments = Array(payments)
      return if payments.empty?

      batch = payments.first.reload.batch
      return unless batch

      names = payments.map { |p| p.person.name }.uniq
      deliver_to_managers(batch.organization, "stipend_payments_on_run", {
        count_words: payments.size == 1 ? "A stipend payment" : "#{payments.size} stipend payments",
        names: names.to_sentence, total: money(payments.sum(&:amount_cents)),
        payday: (batch.payday || Date.current).strftime("%B %-d"),
        payout_run_url: url_helpers.manage_payout_batch_url(batch, **url_options)
      }, path: url_helpers.manage_payout_batch_path(batch))
    end

    # What the person sends, and when, for the first notice: nil when the
    # stipend asks for no report.
    def report_line(stipend)
      return nil unless stipend.reports?

      what = stipend.report == "hours" ? "a short report of what you did, with your hours," : "a short report of what you did"
      period = stipend.frequency == "monthly" ? "month" : "pay period"
      paid = stipend.approval_applies? ? " Each payment is made once a manager approves its report." : ""
      "At the end of each #{period}, you send #{what} from My Payments. You're notified when it's time.#{paid}"
    end

    private

    def deliver_report_request(payment, key)
      stipend = payment.stipend
      pay_line = if stipend.approval_applies?
        "#{money(payment.amount_cents)} for #{payment.period_words} is paid once a manager approves it."
      else
        "#{money(payment.amount_cents)} for #{payment.period_words} is paid on #{payment.pay_on.strftime('%B %-d')}."
      end
      deliver_to_person(stipend, key, {
        title: stipend.title, period: payment.period_words, pay_line: pay_line,
        report_link: url_helpers.my_stipend_report_url(payment, **url_options)
      }, path: url_helpers.my_stipend_report_path(payment))
    end

    def deliver_to_person(stipend, key, variables, path:)
      person = stipend.person
      return unless person&.user

      ContentTemplateService.deliver(
        template_key: key,
        variables: variables.merge(recipient_name: ShiftWords.first_name(person), organization_name: stipend.organization.name),
        sender: nil, recipients: [ person ], organization: stipend.organization,
        notification: { category: "pay", kind: key, path: path }
      )
    end

    def deliver_to_managers(organization, key, variables, path:)
      recipients = organization.payout_notification_users.filter_map(&:person)
      return if recipients.empty?

      ContentTemplateService.deliver(
        template_key: key,
        variables: variables.merge(organization_name: organization.name),
        sender: nil, recipients: recipients, organization: organization,
        notification: { category: "pay", kind: key, path: path }
      )
    end

    def money(cents) = ActiveSupport::NumberHelper.number_to_currency(cents / 100.0)

    def url_helpers = Rails.application.routes.url_helpers

    def url_options
      Rails.application.config.action_mailer.default_url_options || { host: "localhost", port: 3000 }
    end
  end
end
