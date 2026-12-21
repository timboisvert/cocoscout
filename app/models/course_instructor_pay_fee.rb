# frozen_string_literal: true

# The $5.00 a Producer organization pays when CocoScout pays one of its
# course instructors (Tim, 2026-12-21: "charge them $5 (not $3) to pay an
# instructor that isn't themselves if on producer tier"): once per person
# per month, taken from the organization's held course money. On Pro the
# monthly bill's $3 per person paid covers this, and nothing is charged here.
#
# A row is the charge: it debits the organization's balance (OrgCashEntry)
# and is CocoScout's income (CocoScoutLedgerPoster).
class CourseInstructorPayFee < ApplicationRecord
  AMOUNT_CENTS = 500

  belongs_to :organization
  belongs_to :person
  belongs_to :course_offering_payout, optional: true

  validates :month, presence: true
  validates :amount_cents, numericality: { only_integer: true, greater_than: 0 }
  validates :person_id, uniqueness: { scope: %i[organization_id month] }

  # The first of this month, where the organization is.
  def self.month_now(organization)
    Time.current.in_time_zone(CoursePrices.zone(organization)).to_date.beginning_of_month
  end

  def self.charged?(organization, person, month: month_now(organization))
    exists?(organization_id: organization.id, person_id: person.id, month: month)
  end

  # Charges the organization for paying this person this month, once.
  def self.charge!(organization:, person:, payout: nil)
    month = month_now(organization)
    existing = find_by(organization_id: organization.id, person_id: person.id, month: month)
    return existing if existing

    fee = create!(organization: organization, person: person, course_offering_payout: payout, month: month, amount_cents: AMOUNT_CENTS)
    OrgCashEntry.post!(organization: organization, entry_type: "instructor_pay_fee", amount_cents: -AMOUNT_CENTS, source: fee,
                       description: "Paying #{person.name}, #{month.strftime('%B %Y')}")
    fee
  end
end
