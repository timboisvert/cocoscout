# frozen_string_literal: true

class PerformanceCredit < ApplicationRecord
  belongs_to :profileable, polymorphic: true
  belongs_to :performance_section, optional: true
  # The production the performer was cast in on CocoScout, when the credit
  # is for one: the organization confirms it (ProfileShowCredits).
  belongs_to :production, optional: true

  # What a confirmed credit takes from the organization. The role's wording,
  # the section, the link, and the note stay the performer's.
  FROM_THE_ORGANIZATION = %w[title location year_start year_end ongoing].freeze

  # The editor's Section list, in its own words: a section's id, "" for no
  # section, or "new" with the name beside it. Only the owner's own sections
  # are ever looked at, so a credit can't be put under somebody else's.
  attr_reader :section_choice, :new_section_name

  # Validations
  validates :title, presence: true, length: { maximum: 200 }
  validates :section_name, length: { maximum: 50 }, allow_blank: true
  validates :location, length: { maximum: 100 }, allow_blank: true
  validates :role, length: { maximum: 100 }, allow_blank: true
  validates :notes, length: { maximum: 1000 }, allow_blank: true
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
  validate :section_is_the_owners
  validates :position, presence: true, numericality: { only_integer: true, greater_than_or_equal_to: 0 }

  # Scopes
  default_scope { order(:position) }

  # Callbacks
  before_validation :keep_what_the_organization_set
  before_validation :choose_section
  before_validation :clear_year_end_if_ongoing
  before_validation :tidy_link
  before_save :place_by_year, if: :needs_a_place?
  after_destroy :leave_its_show_off

  def confirmed? = production_id.present?

  # Makes this the credit for a show the organization cast them in, or
  # brings a confirmed credit up to date. Returns whether it saved.
  def confirm(production:, title:, location:, year_start:, year_end:)
    @from_the_organization = true
    self.production = production
    assign_attributes(title: title.to_s.truncate(200), location: location.to_s.truncate(100),
                      year_start: year_start, year_end: (year_end unless year_end == year_start), ongoing: false)
    save
  ensure
    @from_the_organization = false
  end

  # The organization no longer has them in it: the credit stays, as one of
  # the performer's own.
  def unconfirm
    update(production: nil)
  end

  # A saved credit takes the choice as it is set: a credit whose section is
  # the only thing changed would otherwise look unchanged and never be
  # saved. A new credit has no owner yet when its fields are set, so it
  # chooses when it is checked.
  def section_choice=(value)
    @section_choice = value.to_s
    return if persisted? && @section_choice == performance_section_id.to_s

    @section_chosen = true
    choose_section if persisted? && @section_choice != "new"
  end

  # A position given by hand is kept, 0 included.
  def position=(value)
    @position_given = true
    super
  end

  def new_section_name=(value)
    @new_section_name = value
    choose_section if persisted? && @section_chosen && section_choice == "new"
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

  # The show's name, the organization, and the years of a confirmed credit
  # are the organization's, whatever a form sends.
  def keep_what_the_organization_set
    return if @from_the_organization || !persisted? || production_id.blank? || will_save_change_to_production_id?

    restore_attributes(FROM_THE_ORGANIZATION & changed)
  end

  # A confirmed credit the performer removes is not offered to them again.
  def leave_its_show_off
    return if destroyed_by_association || production_id.blank? || !profileable.is_a?(Person) || profileable.destroyed?

    profileable.update_column(:shows_left_off_credits, profileable.shows_left_off_credits | [ production_id ])
  end

  def clear_year_end_if_ongoing
    self.year_end = nil if ongoing?
  end

  def year_end_after_year_start
    return if year_end.blank? || year_start.blank?

    return unless year_end < year_start

    errors.add(:year_end, "must be greater than or equal to start year")
  end

  # "blueroom.org/friday" is a link once it says how to reach it. Anything
  # with a scheme of its own is left as typed; the page links only http and
  # https.
  def tidy_link
    return if link_url.nil?

    self.link_url = link_url.strip
    self.link_url = "https://#{link_url}" if link_url.match?(/\A[a-z0-9][a-z0-9.-]*\.[a-z]{2,}(\/|\z)/i)
  end

  def choose_section
    return unless @section_chosen

    @section_chosen = false
    case section_choice
    when "" then self.performance_section = nil
    when "new" then self.performance_section = section_named(new_section_name)
    else
      self.performance_section = profileable&.performance_sections&.find_by(id: section_choice)
      @section_missing = performance_section.nil?
    end
  end

  # The owner's section of that name, made if they have none. A blank name
  # leaves the credit with no section.
  def section_named(name)
    name = name.to_s.squish
    return nil if name.blank? || profileable.nil?

    existing = profileable.performance_sections.detect { |section| section.name.to_s.squish.casecmp?(name) }
    return existing if existing

    section = PerformanceSection.new(profileable: profileable, name: name)
    return section if section.save

    @section_error = section.errors.full_messages.to_sentence
    nil
  end

  def section_is_the_owners
    errors.add(:base, "That section is no longer on your profile.") if @section_missing
    errors.add(:base, "Section #{@section_error.to_s.sub(/\AName /, 'name ')}") if @section_error
    return if performance_section.nil? || profileable.nil?
    return if performance_section.profileable_type == profileable.class.base_class.name && performance_section.profileable_id == profileable.id

    errors.add(:base, "That section is not on this profile.")
  end

  # A new credit, and one moved to another section, takes its place by its
  # year: above the first credit that is older, so a list kept newest first
  # stays that way. A position given by hand is kept.
  def needs_a_place?
    new_record? ? !@position_given : will_save_change_to_performance_section_id?
  end

  def place_by_year
    siblings = PerformanceCredit.unscoped
                                .where(profileable_type: profileable_type, profileable_id: profileable_id, performance_section_id: performance_section_id)
                                .where.not(id: id).order(:position, :id).to_a
    at = siblings.index { |credit| credit.year_start.to_i < year_start.to_i } || siblings.size
    siblings.insert(at, self)
    siblings.each_with_index do |credit, index|
      if credit.equal?(self)
        self.position = index
      elsif credit.position != index
        credit.update_columns(position: index)
      end
    end
  end
end
