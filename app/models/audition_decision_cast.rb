# frozen_string_literal: true

# A date and part an audition decision cast its person in.
class AuditionDecisionCast < ApplicationRecord
  belongs_to :audition_decision
  belongs_to :show
  belongs_to :role
end
