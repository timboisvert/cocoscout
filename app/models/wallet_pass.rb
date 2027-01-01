# frozen_string_literal: true

# A ticket as it sits in a phone's wallet (1.7 plan §5). Made the first time
# the ticket is added to Apple Wallet or Google Wallet (WalletPasses.for),
# and drawn from the ticket each time a phone asks, so it is never a copy
# that can go stale. changed_at is what tells a phone there is something new
# (WalletPasses.changed!).
class WalletPass < ApplicationRecord
  belongs_to :ticket
  # The iPhones holding this pass.
  has_many :registrations, class_name: "WalletPassRegistration", dependent: :delete_all

  before_validation :assign_keys, on: :create

  validates :serial, :auth_token, presence: true

  scope :in_google, -> { where.not(google_saved_at: nil) }
  # Not retired by a transfer: the pass of whoever holds the ticket now.
  scope :live, -> { where(retired_at: nil) }

  # What Apple's web service compares against a phone's "since" tag.
  def change_tag = changed_at.to_i.to_s

  private

  def assign_keys
    self.serial ||= SecureRandom.uuid
    self.auth_token ||= SecureRandom.hex(20)
    self.changed_at ||= Time.current
  end
end
