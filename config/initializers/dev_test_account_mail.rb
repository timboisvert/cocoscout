# frozen_string_literal: true

# Development only. letter_opener opens every email in the browser, and
# bin/dev runs the same schedule as production, so the morning jobs
# (yesterday's ticket sales, today's shows, show summaries) opened a row of
# tabs on Tim's computer before Tim was up. Blocking addresses did not hold:
# @cocoscout.test (2026-11-11), then @prodcopy.test (2026-12-07), then the app
# review account at @demo.cocoscout.com (2026-12-16), because every new test
# manager gets the morning emails by default.
#
# So two kinds of email are not delivered here, and nothing opens:
# - anything the schedule sends, whoever it is addressed to
#   (Dev::ScheduledMail). Run the job by hand to see its email.
# - anything written only to test accounts or to the production copy's
#   rewritten addresses (bin/seed_dev_from_prod).
# An email someone causes by using the site still opens.
if Rails.env.development?
  require Rails.root.join("lib/dev/scheduled_mail").to_s

  class DevTestAccountMailInterceptor
    TEST_DOMAINS = %w[@cocoscout.test @prodcopy.test @demo.cocoscout.com].freeze

    def self.delivering_email(message)
      return unless Dev::ScheduledMail.on? || only_test_accounts?(message)

      message.perform_deliveries = false
      Rails.logger.info("[dev mail] Not opened: #{message.subject.inspect} (#{Dev::ScheduledMail.on? ? 'sent by the schedule' : 'written only to test accounts'})")
    end

    def self.only_test_accounts?(message)
      recipients = Array(message.to) + Array(message.cc) + Array(message.bcc)
      recipients.any? && recipients.all? { |address| address.to_s.downcase.end_with?(*TEST_DOMAINS) }
    end
  end

  Rails.application.config.after_initialize do
    ActiveJob::Base.prepend(Dev::ScheduledMail::Job)
    ActionMailer::Base.register_interceptor(DevTestAccountMailInterceptor)
  end

  # The gem's models are reloaded with the app's.
  Rails.application.config.to_prepare do
    SolidQueue::RecurringTask.prepend(Dev::ScheduledMail::Task)
  end
end
