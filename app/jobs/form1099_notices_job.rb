# frozen_string_literal: true

# Each morning, in January until the 1099s are due: a notification to an
# organization's owner and managers when there is something left to do on last
# year's 1099s (Form1099Notices). The rest of the year it does nothing.
class Form1099NoticesJob < ApplicationJob
  queue_as :background

  def perform(now: Time.current)
    Form1099Notices.sweep(now: now)
  end
end
