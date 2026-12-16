# frozen_string_literal: true

# Development only (config/initializers/dev_test_account_mail.rb loads it).
#
# Knows whether an email comes from the schedule (config/recurring.yml) or
# from something a person did. A task the schedule queues is marked, and so
# is every job that job queues in turn, down to the email's own delivery, so
# the morning emails can be left unopened whoever they are addressed to.
module Dev
  module ScheduledMail
    MARK = "dev_from_schedule"
    STATE = :dev_from_schedule

    def self.on? = !!ActiveSupport::IsolatedExecutionState[STATE]

    def self.mark
      before = ActiveSupport::IsolatedExecutionState[STATE]
      ActiveSupport::IsolatedExecutionState[STATE] = true
      yield
    ensure
      ActiveSupport::IsolatedExecutionState[STATE] = before
    end

    # On SolidQueue::RecurringTask.
    module Task
      def enqueue(...) = ScheduledMail.mark { super }
    end

    # On ActiveJob::Base: the mark travels in the job's own data.
    module Job
      def serialize
        @dev_from_schedule || ScheduledMail.on? ? super.merge(MARK => true) : super
      end

      def deserialize(job_data)
        super
        @dev_from_schedule = job_data[MARK]
      end

      def perform_now
        @dev_from_schedule ? ScheduledMail.mark { super } : super
      end
    end
  end
end
