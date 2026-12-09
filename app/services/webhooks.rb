# frozen_string_literal: true

# Telling an organization's servers what happened (WebhookEndpoint). An event
# is queued once per endpoint that wants it and delivered by
# WebhookDeliveryJob, after the change that caused it commits.
#
#   Webhooks.publish(organization, "order.paid") { { order: Api::Presenters.order(order) } }
#
# The block builds the event's data, and runs only when an endpoint wants
# the event, so a sale or check-in at an organization without webhooks
# does no extra work.
#
# Test keys never cause deliveries (nothing they do stays). Endpoints in test
# mode only get "Send a test event" from the endpoint's page.
module Webhooks
  module_function

  # "Send a test event": a ping to one endpoint, whatever its events.
  def ping!(endpoint)
    uid = "evt_#{SecureRandom.base58(20)}"
    payload = { id: uid, type: "ping", created_at: Time.current.iso8601, organization_id: endpoint.organization_id,
                data: { message: "A test event from CocoScout." } }
    delivery = endpoint.webhook_deliveries.create!(event: "ping", event_uid: uid, payload: payload, next_attempt_at: Time.current)
    WebhookDeliveryJob.perform_later(delivery.id)
    delivery
  end

  def safely(event)
    yield
  rescue StandardError => e
    Rails.error.report(e, context: { webhook_event: event })
    nil
  end

  # Checkouts started through the API whose ten minutes ran out unpaid
  # (ExpireTicketHoldsJob, and a seat's stale hold let go early): the tool
  # that made each one hears its seats went back.
  def checkouts_expired(orders)
    orders.each do |order|
      next unless order.api_key_id

      safely("checkout.expired") do
        TimeZones.use(order.organization&.time_zone || TimeZones.default) do
          publish(order.organization, "checkout.expired") { { checkout: Api::Presenters.checkout(order) } }
        end
      end
    end
  end

  def publish(organization, event, data = nil, mode: "live", &build)
    return if organization.nil? || Api::TestMode.on?
    raise ArgumentError, "unknown webhook event #{event}" unless WebhookEndpoint::EVENTS.include?(event)

    endpoints = organization.webhook_endpoints.enabled.where(mode: mode).select { |e| e.wants?(event) }
    return if endpoints.empty?

    data = build.call if build

    uid = "evt_#{SecureRandom.base58(20)}"
    payload = { id: uid, type: event, created_at: Time.current.iso8601, organization_id: organization.id, data: data }
    endpoints.each do |endpoint|
      delivery = endpoint.webhook_deliveries.create!(event: event, event_uid: uid, payload: payload, next_attempt_at: Time.current)
      ActiveRecord.after_all_transactions_commit { WebhookDeliveryJob.perform_later(delivery.id) }
    end
  rescue StandardError => e
    # A webhook must never break the sale or check-in that caused it.
    Rails.error.report(e, context: { webhook_event: event, organization_id: organization&.id })
    nil
  end
end
