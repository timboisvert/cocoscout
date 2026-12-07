# frozen_string_literal: true

# A sent newsletter's clicks, drawn on the email itself (the redesign's
# report; Tim, 2026-12-07): the email is drawn the way its preview draws it,
# and each link carries its own count in the place the reader saw it.
#
# Clicks are counted by link (FollowerEmailLink, one row per address the
# sent email carried). The email is drawn as it would be written today, so:
#
#   - a link that is in the email more than once has one count, drawn on
#     its button when it has one, otherwise on the first place it appears;
#   - a link the sent email carried that today's drawing doesn't have (a
#     block that fills itself with "everything coming up" has moved on) is
#     not drawn. It is listed under the email instead (`undrawn`), so no
#     click is ever left out.
#
# `places` is every link with its words and counts, for the list a phone
# shows in place of the drawing.
class FollowerEmailClickMap
  Place = Struct.new(:link, :label, :clicks, :readers, :drawn, keyword_init: true)

  BADGE = "display:inline-block;margin:6px 0 0 8px;padding:2px 10px;border-radius:999px;font:600 12px/18px -apple-system,BlinkMacSystemFont,'Segoe UI',Helvetica,Arial,sans-serif;" \
          "white-space:nowrap;vertical-align:middle;letter-spacing:0;text-transform:none;text-decoration:none"
  COUNTED = "background-color:#111827;color:#ffffff"
  NONE = "background-color:#f3f4f6;color:#4b5563"

  # An address without its scheme and campaign marks, to show.
  def self.short_url(url)
    url.to_s.sub(%r{\Ahttps?://(www\.)?}, "").sub(/[?&]utm_[^#]*/, "").chomp("/")
  end

  # The show a link sells tickets for, when it is a CocoScout ticket page
  # (/tickets/<box office>/<date>); nil for any other link.
  def self.show_for(url)
    match = URI.parse(url.to_s).path.to_s.match(%r{\A/tickets/([^/]+)/([^/]+)/?\z})
    return nil unless match

    profile = TicketingProfile.find_by(slug: match[1].downcase)
    listing = profile && TicketListing.includes(show: :production).find_by(organization_id: profile.organization_id, slug: match[2])
    listing&.show
  rescue URI::InvalidURIError
    nil
  end

  def self.show_name(show) = show.secondary_name.presence || show.production.name

  def initialize(email, report: nil)
    @email = email
    @report = report || FollowerEmailReport.new(email)
  end

  # Every link the sent email carried, most clicked first.
  def places
    draw
    @places
  end

  # The email's HTML with each link's count beside it; nil when the email
  # could not be drawn (the page then shows the list alone, and says so).
  def html
    draw
    @html
  end

  def undrawn = places.reject(&:drawn)
  def any_clicks? = places.any? { |place| place.clicks.positive? }

  private

  def draw
    return if defined?(@places)

    links = @report.links
    readers = links.to_h { |link, people| [ link.id, people ] }
    by_url = links.map(&:first).index_by(&:url)
    anchors = Hash.new { |hash, key| hash[key] = [] }
    document = rendered
    if document
      document.css("a[href]").each do |anchor|
        url = anchor["href"].to_s
        next if url.match?(FollowerEmailTracking::UNTRACKED) || !url.match?(%r{\Ahttps?://}i)

        link = by_url[url]
        anchors[link.id] << anchor if link
      end
    end
    @places = links.map do |link, _|
      anchor = chosen(anchors[link.id])
      badge!(document, anchor, link) if anchor
      Place.new(link: link, label: label_for(link, anchor), clicks: link.clicks_count.to_i, readers: readers[link.id].to_i, drawn: anchor.present?)
    end
    if document
      head = document.at_css("head")
      head&.prepend_child(%(<base target="_blank">))
      @html = document.to_html
    else
      @html = nil
    end
  end

  # The email as its preview draws it, parsed; nil when it can't be drawn.
  def rendered
    message = FollowerMailer.preview(@email, nil).message
    html = message.html_part ? message.html_part.body.decoded : message.body.decoded
    Nokogiri::HTML(html)
  rescue StandardError => e
    Rails.logger.error("[FollowerEmailClickMap] email #{@email.id}: #{e.class}: #{e.message}")
    nil
  end

  # Of the places a link appears, the one its count is drawn on.
  def chosen(anchors)
    anchors.find { |anchor| anchor["class"].to_s.split.include?("button") } || anchors.first
  end

  def badge!(document, anchor, link)
    clicks = link.clicks_count.to_i
    words = clicks.zero? ? "No clicks" : "#{ActiveSupport::NumberHelper.number_to_delimited(clicks)} #{clicks == 1 ? 'click' : 'clicks'}"
    badge = Nokogiri::XML::Node.new("span", document)
    badge["style"] = "#{BADGE};#{clicks.zero? ? NONE : COUNTED}"
    badge["data-clicks"] = clicks.to_s
    badge.content = words
    anchor.add_next_sibling(badge)
  end

  # What to call a link in a list: the words on it and the show it sells,
  # or its address.
  def label_for(link, anchor)
    show = self.class.show_for(link.url)
    words = anchor&.text.to_s.squish.presence
    words ||= anchor&.at_css("img")&.[]("alt").to_s.squish.presence&.then { |alt| "Picture of #{alt}" }
    if show && words then "#{words}, #{self.class.show_name(show)}"
    elsif show then "Tickets for #{self.class.show_name(show)}"
    else words || self.class.short_url(link.url)
    end
  end
end
