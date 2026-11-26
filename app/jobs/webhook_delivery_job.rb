# frozen_string_literal: true

require "net/http"

# Delivers one webhook (WebhookDelivery): POST the JSON with its signature,
# and count anything but a 2xx in ten seconds as a failure. Failures are
# retried on WebhookDelivery::BACKOFF (about three days); an endpoint that
# fails WebhookEndpoint::DISABLE_AFTER times in a row is turned off and its
# maker gets a notification.
class WebhookDeliveryJob < ApplicationJob
  queue_as :default

  TIMEOUT = 10

  def perform(delivery_id)
    delivery = WebhookDelivery.find_by(id: delivery_id)
    return if delivery.nil? || delivery.status != "pending"

    endpoint = delivery.webhook_endpoint
    return delivery.update!(status: "failed", next_attempt_at: nil) if endpoint.disabled?

    body = delivery.payload.to_json
    status, response_body = post(endpoint, body)
    delivery.attempts += 1
    if status.between?(200, 299)
      delivery.update!(status: "delivered", delivered_at: Time.current, response_status: status, response_body: response_body, next_attempt_at: nil)
      endpoint.update_column(:failure_count, 0) if endpoint.failure_count.positive?
    else
      failed!(delivery, endpoint, status, response_body)
    end
  end

  private

  def post(endpoint, body)
    uri = URI.parse(endpoint.url)
    http = Net::HTTP.new(uri.host, uri.port)
    http.use_ssl = uri.scheme == "https"
    http.open_timeout = TIMEOUT
    http.read_timeout = TIMEOUT
    request = Net::HTTP::Post.new(uri.request_uri)
    request["Content-Type"] = "application/json"
    request["User-Agent"] = "CocoScout-Webhooks/1"
    request["CocoScout-Signature"] = Webhooks::Signature.header(endpoint.secret, body)
    request.body = body
    response = http.request(request)
    [ response.code.to_i, response.body.to_s.truncate(250) ]
  rescue StandardError => e
    [ 0, "#{e.class}: #{e.message}".truncate(250) ]
  end

  def failed!(delivery, endpoint, status, response_body)
    wait = WebhookDelivery::BACKOFF[delivery.attempts - 1]
    delivery.assign_attributes(response_status: status, response_body: response_body)
    if wait
      delivery.update!(next_attempt_at: wait.minutes.from_now)
      self.class.set(wait: wait.minutes).perform_later(delivery.id)
    else
      delivery.update!(status: "failed", next_attempt_at: nil)
    end
    endpoint.increment!(:failure_count)
    disable!(endpoint) if endpoint.failure_count >= WebhookEndpoint::DISABLE_AFTER && !endpoint.disabled?
  end

  def disable!(endpoint)
    endpoint.update!(disabled_at: Time.current)
    WebhookEndpointNotices.disabled(endpoint)
  end
end
