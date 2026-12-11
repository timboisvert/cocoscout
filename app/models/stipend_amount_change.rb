# frozen_string_literal: true

# A stipend's new amount and the date it starts. Payments already on a run,
# paid another way, or skipped keep the amount they had.
class StipendAmountChange < ApplicationRecord
  belongs_to :stipend, inverse_of: :amount_changes
  belongs_to :changed_by, class_name: "User", optional: true

  validates :effective_on, presence: true, uniqueness: { scope: :stipend_id }
  validates :amount_cents, numericality: { only_integer: true, greater_than: 0 }
end
