# frozen_string_literal: true

# What an organization that says it is a nonprofit keeps beside the answer
# (organizations.nonprofit): the kind of nonprofit, the month its year
# starts, who signs letters to donors, its IRS letter, and its state's sales
# tax exemption certificate. Its legal name, EIN, and state are the payer
# details it already has (OrganizationTaxSetting).
#
# Nothing reads this record directly: NonprofitStatus is the one reader.
class NonprofitProfile < ApplicationRecord
  KINDS = %w[c3 exempt_body sponsored other].freeze

  belongs_to :organization
  belongs_to :answered_by, class_name: "User", optional: true
  belongs_to :irs_confirmed_by, class_name: "User", optional: true

  has_one_attached :irs_letter
  has_one_attached :exemption_certificate

  before_validation :tidy

  validates :organization_id, uniqueness: true
  validates :kind, inclusion: { in: KINDS }, allow_nil: true
  validates :year_start_month, inclusion: { in: 1..12 }
  validates :exemption_state, inclusion: { in: UsStates::NAMES.keys }, allow_nil: true
  validates :signer_name, :signer_title, length: { maximum: 120 }
  validates :exemption_number, length: { maximum: 60 }

  private

  def tidy
    self.kind = kind.presence
    self.signer_name = signer_name.to_s.squish.presence
    self.signer_title = signer_title.to_s.squish.presence
    self.exemption_number = exemption_number.to_s.squish.presence
    self.exemption_state = UsStates.code(exemption_state)
  end
end
