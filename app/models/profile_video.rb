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
  PLAYER_ALLOW = "accelerometer; autoplay; clipboard-write; encrypted-media; fullscreen; gyroscope; picture-in-picture"

  # Where the video plays from, in a frame on our own page. Nil when the link
  # is to a site whose videos can't play here, and then the page links to it.
  # Built from the checked id, never from the link as typed.
  def embed_src(autoplay: false)
    case video_type&.to_sym
    when :youtube
      video_id = extract_youtube_id
      video_id && "https://www.youtube.com/embed/#{video_id}#{'?autoplay=1' if autoplay}"
    when :vimeo
      video_id = extract_vimeo_id
      video_id && "https://player.vimeo.com/video/#{video_id}#{'?autoplay=1' if autoplay}"
    when :google_drive
      file_id = extract_google_drive_id
      file_id && "https://drive.google.com/file/d/#{file_id}/preview"
    end
  end

  def playable? = embed_src.present?

  # The video's own picture, shown until someone presses play so the page
  # loads no player it doesn't need. Only YouTube's can be told from the link.
  def poster_url
    video_id = youtube? ? extract_youtube_id : nil
    video_id && "https://i.ytimg.com/vi/#{video_id}/hqdefault.jpg"
  end

  def embed_html
    src = embed_src
    return nil unless src

    player(src: src, frameborder: "0", allowfullscreen: true, allow: PLAYER_ALLOW)
  end

  # What the page calls the video when it has no name of its own.
  def display_title = title.presence || "#{site_name} video"

  # The site the video is on: "YouTube", or the link's own host for a site we
  # have no player for ("instagram.com").
  def site_name
    return platform unless other?

    URI.parse(url.to_s).host.to_s.delete_prefix("www.").presence || "Video"
  rescue URI::InvalidURIError
    "Video"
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
