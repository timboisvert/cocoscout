# frozen_string_literal: true

class PersonInvitation < ApplicationRecord
  belongs_to :organization, optional: true
  belongs_to :talent_pool, optional: true

  normalizes :email, with: ->(e) { e.strip.downcase }

  validates :email, presence: true, format: { with: URI::MailTo::EMAIL_REGEXP, message: "must be a valid email address" }
  validates :token, presence: true, uniqueness: true

  before_validation :generate_token, on: :create

  scope :pending, -> { where(accepted_at: nil, declined_at: nil) }

  def generate_token
    self.token ||= SecureRandom.hex(20)
  end

  def pending?
    accepted_at.nil? && declined_at.nil?
  end

  # How long the emailed link can choose the password of an account nobody
  # has used yet. After that the link still joins, for someone who signs in
  # first (a code to the invited address), so nobody is stranded and an old
  # email isn't a way in for whoever holds it. Every invitation accepted
  # before this was added (67) was accepted within 18 days.
  PASSWORD_LINK_LIFETIME = 30.days

  def password_link_expired?
    created_at < PASSWORD_LINK_LIFETIME.ago
  end
end
