# frozen_string_literal: true

# An address no organization on CocoScout emails again: it bounced for good or
# its owner marked an email as spam. Protects CocoScout's sending reputation.
class EmailSuppression < ApplicationRecord
  REASONS = %w[bounced complained].freeze
  # The domain ordinary mail goes out from (config/environments/production.rb).
  MAILGUN_DOMAIN = "cocoscout.com"

  normalizes :email, with: ->(email) { email.to_s.strip.downcase }

  validates :email, presence: true, uniqueness: true
  validates :reason, inclusion: { in: REASONS }

  def self.suppressed?(email)
    exists?(email: email.to_s.strip.downcase)
  end

  def self.suppress!(email, reason:, source: nil)
    create!(email: email, reason: reason, source: source)
  rescue ActiveRecord::RecordNotUnique, ActiveRecord::RecordInvalid
    find_by(email: email.to_s.strip.downcase)
  end

  # Takes the address off the list (superadmin, Do not email), here and at
  # Mailgun, which keeps its own list of bounces and spam reports for
  # ordinary mail and refuses an address on it whatever this table says.
  # Followers marked bounced or complained stay as they are. True when
  # Mailgun's record is cleared, false when it couldn't be, nil where there
  # is no Mailgun to reach (development, tests).
  def lift!
    destroy!
    self.class.clear_at_mailgun(email)
  end

  def self.clear_at_mailgun(email)
    key = ENV["MAILGUN_API_KEY"].presence
    return nil unless key && Rails.env.production?

    lists = Mailgun::Client.new(key).suppressions(MAILGUN_DOMAIN)
    %i[delete_bounce delete_complaint].each do |call|
      lists.public_send(call, email)
    rescue Mailgun::CommunicationError => e
      # Not on that list: there was nothing to clear.
      raise unless e.respond_to?(:status) ? e.status.to_i == 404 : e.message.include?("404")
    end
    true
  rescue StandardError => e
    Rails.logger.error("[EmailSuppression] couldn't clear #{email} at Mailgun: #{e.class}: #{e.message}")
    false
  end
end
