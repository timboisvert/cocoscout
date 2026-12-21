# frozen_string_literal: true

class ProfileVideo < ApplicationRecord
  belongs_to :profileable, polymorphic: true

  # Enums
  enum :video_type, { youtube: 0, vimeo: 1, google_drive: 2, other: 3, instagram: 4, tiktok: 5 }, default: :other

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
  before_save :start_over_for_a_new_link, if: :will_save_change_to_url?
  after_commit :ask_its_site_later, on: %i[create update]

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
  VIMEO_KEY = /\A[0-9a-f]{6,32}\z/
  GOOGLE_DRIVE_ID = /\A[A-Za-z0-9_-]{10,100}\z/
  INSTAGRAM_ID = /\A[A-Za-z0-9_-]{5,40}\z/
  TIKTOK_ID = /\A\d{8,25}\z/

  # The sites a video's picture may come from. The address of a picture is
  # something a site sent us, and it is printed on a public page.
  POSTER_HOSTS = %w[i.ytimg.com i.vimeocdn.com].freeze

  # The player for a public page, already safe to print: the tag helper
  # escapes every attribute. Nil when the link has no player.
  PLAYER_ALLOW = "accelerometer; autoplay; clipboard-write; encrypted-media; fullscreen; gyroscope; picture-in-picture"

  # Where the video plays from, in a frame on our own page. Nil when the link
  # is to a site whose videos can't play here, and then the page links to it.
  # Built from the checked id, never from the link as typed.
  def embed_src(autoplay: false)
    case video_type&.to_sym
    when :youtube
      # Started by a press of play, it is also asked to say when it ends
      # (enablejsapi), so the page can offer the next clip.
      video_id = extract_youtube_id
      video_id && "https://www.youtube.com/embed/#{video_id}#{'?autoplay=1&enablejsapi=1' if autoplay}"
    when :vimeo
      # An unlisted video plays only with the key from its link (h).
      video_id = extract_vimeo_id
      query = [ (key = extract_vimeo_key) && "h=#{key}", autoplay && "autoplay=1" ].select(&:present?).join("&")
      video_id && "https://player.vimeo.com/video/#{video_id}#{"?#{query}" if query.present?}"
    when :google_drive
      file_id = extract_google_drive_id
      file_id && "https://drive.google.com/file/d/#{file_id}/preview"
    when :instagram
      kind, code = extract_instagram_post
      code && "https://www.instagram.com/#{kind}/#{code}/embed/"
    when :tiktok
      video_id = extract_tiktok_id
      video_id && "https://www.tiktok.com/player/v1/#{video_id}#{'?autoplay=1' if autoplay}"
    end
  end

  # False when the link has no player, and when its site said the video can't
  # play on another site's page (private, or embedding turned off). Then the
  # page shows a button that opens the video where it is.
  def playable? = embed_src.present? && plays_here != false

  # A phone video, taller than it is wide: the page gives it a tall player.
  def tall? = instagram? || tiktok? || (youtube? && url.to_s.include?("/shorts/"))

  # The address its site knows the video by, built from the checked id. It is
  # what we send when asking the site about the video.
  def canonical_url
    case video_type&.to_sym
    when :youtube then (id = extract_youtube_id) && "https://www.youtube.com/watch?v=#{id}"
    when :vimeo then (id = extract_vimeo_id) && "https://vimeo.com/#{id}"
    when :tiktok then (id = extract_tiktok_id) && "https://www.tiktok.com/@_/video/#{id}"
    end
  end

  # The video's own picture, shown until someone presses play so the page
  # loads no player it doesn't need. YouTube's can be told from the link;
  # another site's is the one it gave us when we asked.
  def poster_url
    video_id = youtube? ? extract_youtube_id : nil
    return "https://i.ytimg.com/vi/#{video_id}/hqdefault.jpg" if video_id

    stored = self[:poster_url]
    return nil if stored.blank?

    uri = URI.parse(stored)
    stored if uri.is_a?(URI::HTTPS) && POSTER_HOSTS.include?(uri.host)
  rescue URI::InvalidURIError
    nil
  end

  # "2:48", or "1:02:07" for an hour and more. Nil when its site didn't say.
  def length_text
    seconds = duration_seconds.to_i
    return nil unless seconds.positive?

    hours, rest = seconds.divmod(3600)
    minutes, secs = rest.divmod(60)
    hours.positive? ? format("%d:%02d:%02d", hours, minutes, secs) : format("%d:%02d", minutes, secs)
  end

  # "YouTube · 2:48", the line under a video's name.
  def site_and_length = [ site_name, length_text ].compact.join(" · ")

  # Keep what its site said about the video (VideoLinkDetails::Details).
  # Nothing is kept from an answer that never came, so it is asked again.
  def take_details(details)
    return if details.nil? || !details.answered

    self.found_title = details.title.to_s.strip.first(200).presence
    self[:poster_url] = details.poster_url.to_s.first(500).presence
    self.duration_seconds = details.duration_seconds
    self.plays_here = details.plays_here
    self.details_checked_at = Time.current
  end

  def embed_html
    src = embed_src
    return nil unless src

    player(src: src, frameborder: "0", allowfullscreen: true, allow: PLAYER_ALLOW)
  end

  # What the page calls the video when it has no name of its own.
  def display_title = title.presence || found_title.presence || "#{site_name} video"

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
    when :instagram then "Instagram"
    when :tiktok then "TikTok"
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
    elsif link_host_is?("instagram.com")
                        :instagram
    elsif link_host_is?("tiktok.com")
                        :tiktok
    else
                        :other
    end
  end

  def link_host_is?(site)
    host = URI.parse(url.to_s).host.to_s.downcase
    host == site || host.end_with?(".#{site}")
  rescue URI::InvalidURIError
    false
  end

  # A new link is a new video: what the last one's site said goes, and what
  # was found when this link was pasted (kept a few minutes by
  # VideoLinkDetails) comes in. Nothing is asked of any site here.
  def start_over_for_a_new_link
    if persisted?
      self.found_title = nil
      self[:poster_url] = nil
      self.duration_seconds = nil
      self.plays_here = nil
      self.details_checked_at = nil
    end
    take_details(VideoLinkDetails.remembered(self)) if details_checked_at.nil?
  end

  def ask_its_site_later
    return unless saved_change_to_url? && details_checked_at.nil? && VideoLinkDetails.asks?(self)

    ProfileVideoDetailsJob.perform_later(self)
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
    elsif (match = url.match(%r{youtube\.com/(?:shorts|live)/([^/?#]+)}))
      match[1]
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

  # The key of an unlisted Vimeo video: vimeo.com/123/abc123 or ?h=abc123.
  def extract_vimeo_key
    key = url.to_s[%r{vimeo\.com/(?:video/)?\d+/([0-9a-f]+)}, 1] || url.to_s[/[?&]h=([0-9a-f]+)/, 1]
    key if key.to_s.match?(VIMEO_KEY)
  end

  # ["reel", "C8abc"] for instagram.com/reel/C8abc, and "p" for a post. A link
  # to someone's whole account has no video in it.
  def extract_instagram_post
    match = url.to_s.match(%r{instagram\.com/(?:[^/?#]+/)?(p|reel|reels|tv)/([^/?#]+)})
    return nil unless match && match[2].match?(INSTAGRAM_ID)

    [ match[1] == "p" ? "p" : "reel", match[2] ]
  end

  # tiktok.com/@name/video/123. A short vm.tiktok.com link carries no id.
  def extract_tiktok_id
    id = url.to_s[%r{tiktok\.com/(?:@[^/?#]+/)?video/(\d+)}, 1]
    id if id.to_s.match?(TIKTOK_ID)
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
