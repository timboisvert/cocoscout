# frozen_string_literal: true

# One thing a person has to do (any one of them is enough) to be suggested
# for a role or act (RoleFill).
class RoleCastingLabel < ApplicationRecord
  belongs_to :role
  belongs_to :casting_label
end
