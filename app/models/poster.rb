# frozen_string_literal: true

class Poster < ApplicationRecord
  include HierarchicalStorageKey

  belongs_to :production

  has_one_attached :image, dependent: :purge_later do |attachable|
    # Posters display at 3:4 aspect (Instagram portrait, 1080x1440 source).
    # See Show#poster for the same convention.
    attachable.variant :small, resize_to_limit: [ 300, 400 ], format: :jpeg, saver: { quality: 85 }, preprocessed: true
    # Big enough to lead a ticket page, shown whole (never cropped).
    attachable.variant :large, resize_to_limit: [ 1200, 1600 ], format: :jpeg, saver: { quality: 85 }
  end

  validates :name, length: { maximum: 255 }, allow_blank: true
  validate :image_content_type

  after_create :set_as_primary_if_only_poster
  before_validation :unset_other_primaries, if: :will_save_change_to_is_primary?
  # A new main poster, a new picture on it, or the main poster gone: the
  # production looks different on the organization's own website.
  after_commit :publish_production_change

  scope :primary, -> { where(is_primary: true) }

  def safe_image_variant(variant_name)
    return nil unless image.attached?

    image.variant(variant_name)
  rescue ActiveStorage::InvariableError, ActiveStorage::FileNotFoundError => e
    Rails.logger.error("Failed to generate variant for poster #{id} image: #{e.message}")
    nil
  end

  private

  def publish_production_change
    return unless is_primary? || saved_change_to_is_primary?

    Production.find_by(id: production_id)&.publish_details_change(poster: true)
  end

  def image_content_type
    return unless image.attached? && !image.content_type.in?(%w[image/jpeg image/jpg image/png])

    errors.add(:image, "Poster must be a JPEG, JPG, or PNG file")
  end

  def set_as_primary_if_only_poster
    return unless production.posters.count == 1

    update_column(:is_primary, true)
  end

  def unset_other_primaries
    return unless is_primary?

    production.posters.where(is_primary: true).where.not(id: id).update_all(is_primary: false)
  end
end
