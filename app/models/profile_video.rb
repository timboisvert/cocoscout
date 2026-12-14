# frozen_string_literal: true

class ProfileVideo < ApplicationRecord
  belongs_to :profileable, polymorphic: true

  # Enums
  enum :video_type, { youtube: 0, vimeo: 1, google_drive: 2, other: 3 }, default: :other

  # Validations
  validates :url, presence: true
  validate :url_is_a_web_address
  validates :title, length: { maximum: 100 }
  validates :position, presence: true, numericality: { only_integer: true, greater_than_or_equal_to: 0 }

  # Scopes
  default_scope { order(:position) }

  # Callbacks
  before_validation :detect_video_type
  before_validation :set_default_position, on: :create

  # Returns the URL only if it has an http/https scheme. Guards against
  # legacy rows predating the format validator, which could in theory hold
  # javascript: or data: URLs and XSS managers viewing the profile.
  def safe_url
    return nil if url.blank?

    uri = URI.parse(url)
    %w[http https].include?(uri.scheme) ? url : nil
  rescue URI::InvalidURIError
    nil
  end

  # What a video's id may be made of. The id goes into the player's address
  # on a public page, and it comes out of a link somebody typed: a link that
  # is a perfectly good web address can still carry markup in it
  # (watch?v=abc%22%3E%3Cscript%3E decodes to abc"><script>), so the id
  # itself is checked, and a link whose id doesn't fit has no player and
  # shows as a plain link.
  YOUTUBE_ID = /\A[A-Za-z0-9_-]{11}\z/
  VIMEO_ID = /\A\d{1,20}\z/
  GOOGLE_DRIVE_ID = /\A[A-Za-z0-9_-]{10,100}\z/

  # The player for a public page, already safe to print: the tag helper
  # escapes every attribute. Nil when the link has no player.
  def embed_html
    case video_type&.to_sym
    when :youtube
      video_id = extract_youtube_id
      return nil unless video_id

      player(src: "https://www.youtube.com/embed/#{video_id}", frameborder: "0", allowfullscreen: true,
             allow: "accelerometer; autoplay; clipboard-write; encrypted-media; gyroscope; picture-in-picture")
    when :vimeo
      video_id = extract_vimeo_id
      return nil unless video_id

      player(src: "https://player.vimeo.com/video/#{video_id}", frameborder: "0", allowfullscreen: true,
             allow: "autoplay; fullscreen; picture-in-picture")
    when :google_drive
      file_id = extract_google_drive_id
      return nil unless file_id

      player(src: "https://drive.google.com/file/d/#{file_id}/preview", allow: "autoplay")
    end
  end

  def platform
    case video_type&.to_sym
    when :youtube then "YouTube"
    when :vimeo then "Vimeo"
    when :google_drive then "Google Drive"
    else "External"
    end
  end

  private

  def player(**attributes)
    ActionController::Base.helpers.tag.iframe(width: "100%", height: "100%", **attributes)
  end

  # A whole http or https address with a site in it. The old check matched a
  # web address anywhere in the text, so anything could follow one.
  def url_is_a_web_address
    return if url.blank?

    uri = URI.parse(url)
    errors.add(:url, "must be a valid URL") unless uri.is_a?(URI::HTTP) && uri.host.present?
  rescue URI::InvalidURIError
    errors.add(:url, "must be a valid URL")
  end

  def detect_video_type
    return if url.blank?

    self.video_type = if url.include?("youtube.com") || url.include?("youtu.be")
                        :youtube
    elsif url.include?("vimeo.com")
                        :vimeo
    elsif url.include?("drive.google.com")
                        :google_drive
    else
                        :other
    end
  end

  def set_default_position
    return if position.present?

    max_position = profileable&.profile_videos&.maximum(:position) || -1
    self.position = max_position + 1
  end

  def extract_youtube_id
    return nil if url.blank?

    # Handle various YouTube URL formats
    id = if url.include?("youtube.com/watch")
      uri = URI.parse(url)
      CGI.parse(uri.query)["v"]&.first
    elsif url.include?("youtu.be/")
      url.split("youtu.be/").last.split("?").first
    elsif url.include?("youtube.com/embed/")
      url.split("embed/").last.split("?").first
    end
    id if id.to_s.match?(YOUTUBE_ID)
  rescue StandardError
    nil
  end

  def extract_vimeo_id
    return nil if url.blank?

    # Extract Vimeo video ID from various formats
    match = url.match(%r{vimeo\.com/(?:video/)?(\d+)})
    id = match&.[](1)
    id if id.to_s.match?(VIMEO_ID)
  rescue StandardError
    nil
  end

  def extract_google_drive_id
    return nil if url.blank?

    # Extract Google Drive file ID from various formats
    id = if url.include?("/file/d/")
      url.split("/file/d/").last.split("/").first
    elsif url.include?("id=")
      uri = URI.parse(url)
      CGI.parse(uri.query)["id"]&.first
    end
    id if id.to_s.match?(GOOGLE_DRIVE_ID)
  rescue StandardError
    nil
  end
end
