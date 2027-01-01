# frozen_string_literal: true

# A note from the team on a patron, with who wrote it and when. The patron
# may request to see what's written about them, and the box says so.
class PatronNote < ApplicationRecord
  belongs_to :patron, inverse_of: :notes
  belongs_to :user, optional: true

  validates :body, presence: true, length: { maximum: 2_000 }

  def author
    user&.person&.name.presence || written_by.presence || "Someone on the team"
  end
end
