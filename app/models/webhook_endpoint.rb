# frozen_string_literal: true

# Where an organization wants to hear about things as they happen: a URL, the
# events it wants, and a secret its server checks each delivery's signature
# with (Webhooks::Signature). Turned off after 50 failures in a row; the
# person who made it gets a notification.
class WebhookEndpoint < ApplicationRecord
  EVENTS = %w[
    order.paid order.refunded order.moved ticket.checked_in ticket.transferred
    checkout.expired
    show.changed show.canceled show.sold_out production.changed
    registration.confirmed registration.refunded
    follower.added follower.unsubscribed
    patron.created
  ].freeze
  DISABLE_AFTER = 50

  belongs_to :organization
  belongs_to :created_by_user, class_name: "User", optional: true
  has_many :webhook_deliveries, dependent: :delete_all

  encrypts :secret

  validates :url, presence: true, length: { maximum: 2000 }
  validates :mode, inclusion: { in: ApiKey::MODES }
  validate :url_is_https
  validate :events_are_known

  before_validation { self.secret ||= "whsec_" + SecureRandom.base58(32) }

  scope :enabled, -> { where(disabled_at: nil) }

  def wants?(event)
    events.blank? || events.include?(event)
  end

  def disabled? = disabled_at.present?

  private

  def url_is_https
    parsed = URI.parse(url.to_s)
    local = Rails.env.development? && parsed.is_a?(URI::HTTP) && %w[localhost 127.0.0.1].include?(parsed.host)
    errors.add(:url, "must start with https://") unless local || (parsed.is_a?(URI::HTTPS) && parsed.host.present?)
  rescue URI::InvalidURIError
    errors.add(:url, "isn't a web address")
  end

  def events_are_known
    unknown = Array(events) - EVENTS
    errors.add(:events, "include ones CocoScout doesn't send: #{unknown.join(', ')}") if unknown.any?
  end
end
