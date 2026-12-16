# frozen_string_literal: true

# A bill that will leave the company's bank soon, for CocoScout: one added
# by hand, or a correction to one CocoScout expects (CompanyUpcomingBills
# carries each monthly vendor's last bill forward). A correction points at
# the bill it was carried from and the day it was expected, so it stands
# only until the real bill arrives on the Costs page. One marked removed
# isn't coming.
#
# These are only for what the bank needs (BankMustMove). They never
# count in Costs or Profit; a bill does that once it has come.
class CompanyUpcomingBill < ApplicationRecord
  belongs_to :expected_from, class_name: "CompanyExpense", optional: true

  validates :vendor, presence: true
  validates :due_on, presence: true
  validates :amount_cents, numericality: { only_integer: true, greater_than: 0 }
  validates :expected_on, presence: true, if: :expected_from_id

  scope :by_hand, -> { where(expected_from_id: nil) }

  def removed? = removed_at.present?
end
