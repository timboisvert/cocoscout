# frozen_string_literal: true

class AuditionEmailAssignment < ApplicationRecord
  belongs_to :audition_cycle
  belongs_to :assignable, polymorphic: true

  validates :assignable_id, uniqueness: { scope: %i[audition_cycle_id assignable_type] }

  # Helper method for backward compatibility
  def person
    assignable if assignable_type == "Person"
  end

  # Get all recipients for this assignment
  def recipients
    case assignable_type
    when "Person"
      [ assignable ]
    else
      []
    end
  end
end
