# frozen_string_literal: true

class TrainingCredit < ApplicationRecord
  belongs_to :person

  # Validations
  validates :institution, presence: true, length: { maximum: 200 }
  # A class with one teacher often has no program's name: the school, studio,
  # or teacher is enough.
  validates :program, length: { maximum: 200 }
  validates :notes, length: { maximum: 1000 }
  validates :year_start, presence: true, numericality: {
    only_integer: true,
    greater_than_or_equal_to: 1900,
    less_than_or_equal_to: -> { Time.current.year + 5 }
  }
  validates :year_end, numericality: {
    only_integer: true,
    greater_than_or_equal_to: 1900,
    less_than_or_equal_to: -> { Time.current.year + 5 },
    allow_nil: true
  }
  validate :year_end_after_year_start
  validates :position, presence: true, numericality: { only_integer: true, greater_than_or_equal_to: 0 }

  # Scopes
  default_scope { order(:position) }

  # Callbacks
  before_validation :clear_year_end_if_ongoing
  before_validation { self.program = program.to_s }
  before_save :place_by_year, if: -> { new_record? && !@position_given }

  # A position given by hand is kept, 0 included.
  def position=(value)
    @position_given = true
    super
  end

  def display_year_range
    return year_start.to_s if year_end.blank? && !ongoing?
    return year_start.to_s if year_start == year_end && !ongoing?

    "#{year_start}-#{year_end}"
  end

  # In words, as the public profile and the résumé write them: "2024",
  # "2022 to 2024", "2025 to now".
  def display_year_range_with_present
    return "#{year_start} to now" if ongoing?
    return year_start.to_s if year_end.blank?
    return year_start.to_s if year_start == year_end

    "#{year_start} to #{year_end}"
  end

  private

  def clear_year_end_if_ongoing
    self.year_end = nil if ongoing?
  end

  def year_end_after_year_start
    return if year_end.blank? || year_start.blank?

    return unless year_end < year_start

    errors.add(:year_end, "must be greater than or equal to start year")
  end

  # New training takes its place by its year: above the first entry that
  # is older, so a list kept newest first stays that way. A position given
  # by hand is kept.
  def place_by_year
    siblings = TrainingCredit.unscoped.where(person_id: person_id).order(:position, :id).to_a
    at = siblings.index { |training| training.year_start.to_i < year_start.to_i } || siblings.size
    siblings.insert(at, self)
    siblings.each_with_index do |training, index|
      if training.equal?(self)
        self.position = index
      elsif training.position != index
        training.update_columns(position: index)
      end
    end
  end
end
