# frozen_string_literal: true

# "Is this your lead?": an organization that signed up without the lead's
# link and looks like it. A person says yes or no, once.
class LeadMatch < ApplicationRecord
  belongs_to :lead
  belongs_to :organization

  scope :waiting, -> { where(answered_at: nil) }

  def answer!(matched) = update!(matched: matched, answered_at: Time.current)
end
