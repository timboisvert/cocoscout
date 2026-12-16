# frozen_string_literal: true

module Sales
  # Weekday mornings: what to send from the sales inbox (Sales::Reminders).
  class RemindersJob < ApplicationJob
    queue_as :background

    def perform = Reminders.run!
  end
end
