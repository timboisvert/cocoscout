# frozen_string_literal: true

# One thing a performer does, or is good for, as this organization's team
# sees them. Saved through CastingLabels, which refills the pools that match.
class PersonCastingLabel < ApplicationRecord
  belongs_to :casting_label
  belongs_to :person

  validates :person_id, uniqueness: { scope: :casting_label_id }
end
