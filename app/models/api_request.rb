# frozen_string_literal: true

# One call to the API, kept 30 days for the key's page (ApiRequestCleanupJob).
class ApiRequest < ApplicationRecord
  KEEP = 30.days

  belongs_to :api_key
  belongs_to :organization

  scope :recent, -> { order(created_at: :desc) }
end
