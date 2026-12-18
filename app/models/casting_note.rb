# frozen_string_literal: true

# What an organization's team notes about a person, read while casting. One
# for each person, and only the team ever sees it.
class CastingNote < ApplicationRecord
  LONGEST = 2_000

  belongs_to :organization
  belongs_to :person
  belongs_to :updated_by, class_name: "User", optional: true

  normalizes :body, with: ->(body) { body.to_s.strip }
  validates :body, presence: true, length: { maximum: LONGEST }

  # Nothing written takes the note away.
  def self.write!(organization, person, body, by:)
    note = find_or_initialize_by(organization: organization, person: person)
    return note.tap { note.destroy! if note.persisted? } if body.to_s.strip.empty?

    note.tap { note.update!(body: body.to_s.strip.truncate(LONGEST), updated_by: by) }
  end
end
