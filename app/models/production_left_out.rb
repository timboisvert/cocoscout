# frozen_string_literal: true

# Someone who stays in their pools and isn't cast from in this production,
# because its team left them out or because they left it themselves.
class ProductionLeftOut < ApplicationRecord
  belongs_to :production
  belongs_to :person

  validates :person_id, uniqueness: { scope: :production_id }
end
