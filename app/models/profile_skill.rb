# frozen_string_literal: true

class ProfileSkill < ApplicationRecord
  # A skill the performer typed in themself, not one from the list.
  OWN = "your_own"

  belongs_to :profileable, polymorphic: true

  # Validations
  validates :category, presence: true, length: { maximum: 50 }
  validates :skill_name, presence: true, length: { maximum: 50 }
  validates :skill_name, uniqueness: {
    scope: %i[profileable_type profileable_id category],
    message: "is already one of your skills"
  }

  # The performer's own order: the first few are what a producer sees on
  # their profile card.
  default_scope { order(:position, :id) }
  scope :by_category, ->(category) { where(category: category) }

  before_validation :file_under_its_category
  before_create :go_last

  # A position given by hand is kept, 0 included.
  def position=(value)
    @position_given = true
    super
  end

  private

  # A skill typed in by hand that is on the list is the list's skill, with
  # the list's spelling, so it is never there twice.
  def file_under_its_category
    self.skill_name = skill_name.to_s.squish
    return unless category.blank? || category == OWN

    self.category = OWN
    listed = ProfileSkillsService.find_listed(skill_name)
    self.category, self.skill_name = listed if listed
  end

  def go_last
    return if @position_given || profileable.nil?

    last = ProfileSkill.unscoped.where(profileable_type: profileable_type, profileable_id: profileable_id).maximum(:position)
    self.position = last ? last + 1 : 0
  end
end
