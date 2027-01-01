# frozen_string_literal: true

# One address a patron is known by, unique within the organization. A
# merged patron keeps both, so a purchase under either lands on the patron.
class PatronEmail < ApplicationRecord
  belongs_to :organization
  belongs_to :patron, inverse_of: :emails

  normalizes :email, with: ->(email) { email.to_s.strip.downcase }

  validates :email, presence: true, uniqueness: { scope: :organization_id }
end
