# frozen_string_literal: true

require "net/http"

# What a video's own site says about it: its name, its picture, how long it
# is, and whether it may play on another site's page. Asked when a performer
# pastes a link (so they see it is the right video before adding it) and by
# ProfileVideoDetailsJob for a video saved without being asked about.
#
# YouTube, Vimeo, and TikTok answer this for anyone, with no account
# (their "oEmbed" addresses). Instagram answers only an app registered with
# it, and Google Drive not at all, so neither is asked: their videos play
# from the id in the link, and have no picture or length.
#
# The address we ask is always the site's own, with the video's address built
# from its checked id (ProfileVideo#canonical_url): nothing a person typed
# chooses where a request goes.
class VideoLinkDetails
  # answered: the site gave a clear answer (found, private, or no such video).
  # False means we couldn't reach it, and nothing is concluded.
  Details = Struct.new(:answered, :found, :title, :poster_url, :duration_seconds, :plays_here, keyword_init: true)

  ASK = {
    youtube: "https://www.youtube.com/oembed?format=json&url=",
    vimeo: "https://vimeo.com/api/oembed.json?url=",
    tiktok: "https://www.tiktok.com/oembed?url="
  }.freeze

  REMEMBER_FOR = 15.minutes
  OPEN_TIMEOUT = 2
  READ_TIMEOUT = 3

  class << self
    def asks?(video) = ASK.key?(video.video_type&.to_sym) && video.canonical_url.present?

    # Asks the site, and remembers the answer for a few minutes so that
    # pasting a link and then adding it asks once.
    def for(video)
      return nil unless asks?(video)

      details = ask(video)
      Rails.cache.write(cache_key(video), details.to_h, expires_in: REMEMBER_FOR) if details.answered
      details
    end

    # What the editor shows when a link is pasted, before it is added: what
    # was found, or what is wrong with the link, in words for the performer.
    def preview(video)
      if video.url.blank? || video.errors[:url].any?
        return { ok: false, problem: "That doesn’t look like a link. Paste the whole address, starting with https://." }
      end

      details = self.for(video)
      if details&.answered && !details.found
        return { ok: false, problem: "We couldn’t find a video at that link. Check it, and paste it again." }
      end

      video.take_details(details)
      site = video.site_name
      note = if video.embed_src.blank?
        "We can’t play this link in the page. On your page it is a button that opens it on #{site}."
      elsif video.plays_here == false
        "This video is private, or its owner turned off playing on other sites. On your page it is a button that opens it on #{site}."
      end
      { ok: true, site: site, title: video.found_title, poster_url: video.poster_url, length: video.length_text, plays_here: video.playable?, note: note }
    end

    # The answer from a moment ago, if there is one. Never asks.
    def remembered(video)
      return nil unless asks?(video)

      kept = Rails.cache.read(cache_key(video))
      kept && Details.new(**kept.symbolize_keys)
    end

    # The response to one GET: [status, body]. Specs stand in for this.
    def fetch(address)
      uri = URI.parse(address)
      response = Net::HTTP.start(uri.host, uri.port, use_ssl: true, open_timeout: OPEN_TIMEOUT, read_timeout: READ_TIMEOUT) do |http|
        http.get(uri.request_uri, "Accept" => "application/json", "User-Agent" => "CocoScout/1.0 (video link details)")
      end
      [ response.code.to_i, response.body.to_s ]
    end

    private

    def ask(video)
      status, body = fetch(ASK.fetch(video.video_type.to_sym) + CGI.escape(video.canonical_url))
      case status
      when 200 then found(video, JSON.parse(body))
      # Private, or its owner turned off playing on other sites.
      when 401, 403 then Details.new(answered: true, found: true, plays_here: false)
      when 400, 404 then Details.new(answered: true, found: false, plays_here: false)
      else Details.new(answered: false)
      end
    rescue JSON::ParserError, SocketError, SystemCallError, Timeout::Error, OpenSSL::SSL::SSLError, EOFError, Net::HTTPBadResponse, Net::ProtocolError
      Details.new(answered: false)
    end

    def found(video, answer)
      seconds = answer["duration"].to_i
      Details.new(
        answered: true, found: true, plays_here: true,
        title: answer["title"].to_s.squish.first(200).presence,
        # TikTok's pictures stop working after a few hours, so none is kept.
        poster_url: (answer["thumbnail_url"].to_s.presence unless video.tiktok?),
        duration_seconds: (seconds if seconds.positive?)
      )
    end

    def cache_key(video) = [ "video_link_details", video.canonical_url ]
  end
end
