# frozen_string_literal: true

# One event on its way to a WebhookEndpoint, and how its attempts went.
# Retried with backoff for three days (WebhookDeliveryJob).
class WebhookDelivery < ApplicationRecord
  STATUSES = %w[pending delivered failed].freeze
  # Minutes after each failed attempt: about three days in all.
  BACKOFF = [ 1, 5, 30, 120, 360, 720, 1440, 1440 ].freeze

  belongs_to :webhook_endpoint

  validates :status, inclusion: { in: STATUSES }

  scope :recent, -> { order(created_at: :desc) }
end
