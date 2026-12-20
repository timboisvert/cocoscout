# frozen_string_literal: true

# A talent pool an audition decision put its person in.
class AuditionDecisionPool < ApplicationRecord
  belongs_to :audition_decision
  belongs_to :talent_pool
end
