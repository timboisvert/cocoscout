# frozen_string_literal: true

require "net/http"
require "resolv"
require "ipaddr"

# Delivers one webhook (WebhookDelivery): POST the JSON with its signature,
# and count anything but a 2xx in ten seconds as a failure. Failures are
# retried on WebhookDelivery::BACKOFF (about three days); an endpoint that
# fails WebhookEndpoint::DISABLE_AFTER times in a row is turned off and its
# maker gets a notification.
class WebhookDeliveryJob < ApplicationJob
  queue_as :default

  TIMEOUT = 10

  # Never call into a private network: an endpoint is somebody else's
  # server on the internet, not one of ours (or the cloud's metadata
  # address). The host is resolved here and the connection pinned to that
  # address, so a name can't switch to a private one between the check and
  # the call. Development may deliver to localhost, to try webhooks out.
  PRIVATE_RANGES = %w[0.0.0.0/8 10.0.0.0/8 100.64.0.0/10 127.0.0.0/8 169.254.0.0/16 172.16.0.0/12
                      192.168.0.0/16 ::1/128 fc00::/7 fe80::/10 ::ffff:0:0/96].map { |range| IPAddr.new(range) }.freeze

  class PrivateAddress < StandardError; end

  def self.private_address?(ip)
    address = IPAddr.new(ip)
    PRIVATE_RANGES.any? { |range| range.include?(address) }
  rescue IPAddr::InvalidAddressError
    true
  end

  # The address to connect to for a host, or PrivateAddress.
  def self.public_address_for(host)
    addresses = Resolv.getaddresses(host)
    raise PrivateAddress, "#{host} doesn't resolve to an address." if addresses.empty?
    return addresses.first if Rails.env.development? || Rails.env.test?
    raise PrivateAddress, "#{host} is on a private network." if addresses.any? { |ip| private_address?(ip) }

    addresses.first
  end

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
    http.ipaddr = self.class.public_address_for(uri.host)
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
  rescue PrivateAddress => e
    [ 0, e.message ]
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
