# frozen_string_literal: true

# Each morning: a notification to an organization's managers for a sales tax
# return that is coming due or due today, when the organization turned
# reminders on for that tax (SalesTaxReturnNotices).
class SalesTaxRemindersJob < ApplicationJob
  queue_as :background

  def perform(now: Time.current)
    SalesTaxReturnNotices.sweep(now: now)
  end
end
