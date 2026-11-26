# frozen_string_literal: true

# Nightly for the API (plan: ~/.claude/plans/cocoscout-api.md): drop request
# logs older than 30 days, Idempotency-Keys older than a day, sign-in codes
# nobody used, and webhook deliveries older than 30 days.
class ApiHousekeepingJob < ApplicationJob
  queue_as :default

  def perform
    ApiRequest.where(created_at: ...ApiRequest::KEEP.ago).in_batches(of: 5_000).delete_all
    IdempotencyKey.where(created_at: ...IdempotencyKey::KEEP.ago).in_batches(of: 5_000).delete_all
    OauthGrant.where(expires_at: ...1.day.ago).in_batches(of: 5_000).delete_all
    WebhookDelivery.where(created_at: ...30.days.ago).where.not(status: "pending").in_batches(of: 5_000).delete_all
  end
end
