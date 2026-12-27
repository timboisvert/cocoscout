# frozen_string_literal: true

# One donor's year-end letter, kept once it is sent (1.6, Nonprofits):
# who it went to, the year, and what it said they gave. The letter's own
# words are always worked out from the donations (DonorYear), so a letter
# sent again says what is true then.
class DonationLetter < ApplicationRecord
  belongs_to :organization
  belongs_to :sent_by, class_name: "User", optional: true

  validates :year, numericality: { only_integer: true, greater_than: 2000 }
  validates :donor_key, presence: true, uniqueness: { scope: %i[organization_id year] }

  before_validation { self.token ||= SecureRandom.urlsafe_base64(24) }

  def sent? = sent_at.present?
end
