# frozen_string_literal: true

# Each morning: if a newsletter held for a look the day before (or earlier)
# is still waiting, the superadmins are notified again
# (SuperadminNotices.newsletters_still_waiting). The organization was told a
# look usually takes one working day.
class NewsletterWaitingReminderJob < ApplicationJob
  queue_as :background

  def perform(now: Time.current)
    SuperadminNotices.newsletters_still_waiting(now: now)
  end
end
