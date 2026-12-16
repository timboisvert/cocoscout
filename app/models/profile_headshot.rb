# frozen_string_literal: true

class ProfileHeadshot < ApplicationRecord
  include HierarchicalStorageKey

  belongs_to :profileable, polymorphic: true

  # The small pictures of a headshot. JPEG for all of them, for the kinds of
  # file (.jfif) libvips can read and not write.
  SIZES = { tiny: 64, thumb: 100, small: 128, tile: 300 }.transform_values do |side|
    { resize_to_limit: [ side, side ], format: :jpeg, saver: { quality: 85 } }.freeze
  end.freeze

  # These are cut from the whole picture, for a headshot with no frame. One
  # with a frame has its own (#picture), made by ProfileHeadshotPicturesJob.
  has_one_attached :image do |attachable|
    SIZES.each { |name, size| attachable.variant name, **size, preprocessed: ->(headshot) { headshot.frame.blank? } }
  end

  # Categories for headshot types
  CATEGORIES = %w[
    theatrical
    commercial
    character
    comedy
    dramatic
    period
    contemporary
    outdoor
    studio
    lifestyle
  ].freeze

  # Validations
  validates :position, presence: true, numericality: { only_integer: true, greater_than_or_equal_to: 0 }
  validates :category, inclusion: { in: CATEGORIES }, allow_blank: true
  validate :image_content_type

  # Scopes
  default_scope { order(:position) }
  scope :primary, -> { where(is_primary: true) }

  # Where this headshot is cut (HeadshotFrame), or nil: whole, and cut from
  # the middle by the page that shows it.
  def placed
    @placed = HeadshotFrame.from_h(frame) if !defined?(@placed) || @placed_from != frame
    @placed_from = frame
    @placed
  end

  # This headshot as it is shown: one of SIZES by name, or a variant's own
  # steps. Every page that shows a face asks this, never image.variant, so a
  # headshot is cut the same way everywhere.
  def picture(size)
    return image.variant(size) unless placed

    image.variant(crop: placed.crop, **(size.is_a?(Symbol) ? SIZES.fetch(size) : size))
  end

  # How large the picture is, as it is seen: as it was placed, or as storage
  # looked at it, or by reading it.
  def picture_size
    return [ placed.of_width, placed.of_height ] if placed

    known = image.blob.metadata.values_at("width", "height")
    return known.map(&:to_i) if known.all? { |side| side.to_i.positive? }

    image.blob.open { |file| HeadshotFrame.size_of(file.path) }
  end

  # Safely get a picture, returning nil if the image can't be processed
  def safe_image_variant(variant_name)
    return nil unless image.attached?

    picture(variant_name)
  rescue ActiveStorage::InvariableError, ActiveStorage::FileNotFoundError => e
    Rails.logger.error("Failed to generate variant for profile_headshot #{id} image: #{e.message}")
    nil
  end

  # Callbacks
  before_validation :set_default_position, on: :create
  before_validation :clear_other_primaries, if: -> { is_primary == true }
  before_save :place_new_picture, if: -> { attachment_changes["image"].present? && !frame_changed? }
  after_create :set_as_primary_if_first
  after_destroy :set_new_primary_if_needed
  after_commit :invalidate_profileable_cache
  after_commit :make_framed_pictures, on: %i[create update]

  private

  # A picture just chosen is placed (HeadshotFrame.place) while it is still on
  # this machine, so the performer sees it as it will be shown. One sent straight to storage is
  # placed by the job. Another picture never keeps the last one's frame.
  def place_new_picture
    file = attachment_changes["image"].try(:attachable)
    file = file[:io] if file.is_a?(Hash)
    path = file.path if file.respond_to?(:path)
    self.frame = path && File.file?(path) ? HeadshotFrame.place(path)&.to_h : nil
    @place_later = path.blank? && image.attached?
  end

  def make_framed_pictures
    later = @place_later
    @place_later = false
    return unless later || (saved_change_to_frame? && frame.present?)

    ProfileHeadshotPicturesJob.perform_later(self, place: later)
  end

  # Invalidate the parent person cache when headshot changes
  def invalidate_profileable_cache
    return unless profileable.respond_to?(:invalidate_cache)

    profileable.invalidate_cache(:person_card) if profileable.is_a?(Person)
    profileable.invalidate_cache(:person_profile) if profileable.is_a?(Person)
  end

  def set_default_position
    return if position.present?

    max_position = profileable&.profile_headshots&.maximum(:position) || -1
    self.position = max_position + 1
  end

  def set_as_primary_if_first
    # If this is the first headshot and no primary is set, make it primary
    return unless profileable && profileable.profile_headshots.count == 1 && !is_primary

    update_column(:is_primary, true)
  end

  def set_new_primary_if_needed
    # If the destroyed headshot was primary, set the first remaining headshot as primary
    return unless is_primary && profileable
    return if destroyed? # Don't try to update if already destroyed

    first_remaining = profileable.profile_headshots.where.not(id: id).first
    return unless first_remaining

    first_remaining.update_column(:is_primary, true)
  end

  def max_headshots_per_profileable
    return unless profileable

    existing_count = profileable.profile_headshots.where.not(id: id).count
    return unless existing_count >= 10

    errors.add(:base, "Cannot have more than 10 headshots per profile")
  end

  def only_one_primary_per_profileable
    return unless is_primary && profileable

    existing_primary = profileable.profile_headshots.where(is_primary: true).where.not(id: id)
    return unless existing_primary.exists?

    errors.add(:is_primary, "There can only be one primary headshot per profile")
  end

  def clear_other_primaries
    return unless profileable

    Rails.logger.info "Clearing other primaries for headshot #{id}, is_primary: #{is_primary}"
    result = profileable.profile_headshots.where.not(id: id).update_all(is_primary: false)
    Rails.logger.info "Cleared #{result} other primaries"
  end

  def image_content_type
    return unless image.attached?

    return if image.content_type.in?(%w[image/jpeg image/jpg image/png])

    errors.add(:image, "must be a JPG, JPEG, or PNG file")
  end
end
