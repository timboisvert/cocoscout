# frozen_string_literal: true

# Turns an email's blocks (EmailBlocks) into what its templates draw
# (follower_mailer/blocks/_<type>): each block's own fields, with the
# reader's name filled in, shows and courses read from their own records,
# and ticket links marked as coming from this email.
#
# The mailer that includes it sets @follower_email, @organization (nil for
# The Scouting Report), and @fill (the fill-ins for this reader).
module EmailBlockViews
  extend ActiveSupport::Concern

  # {{first_name}}, or {{first_name|friend}} with the word to use when the
  # name isn't known.
  FILL_IN = EmailFillIns::PATTERN

  included do
    helper_method :email_button, :email_show_button
  end

  private

  # View helpers (strip_tags, truncate, link_to) for building the blocks.
  def helpers = ActionController::Base.helpers

  # The one email button (EmailButton), on the sender's colour and shape.
  def email_button(label, url)
    return "".html_safe if label.blank? || url.blank?

    helpers.link_to(label, url, class: "button", style: EmailButton.style(background: @accent, shape: @button_shape),
                                data: { button_color: @accent, button_shape: @button_shape })
  end

  # A date's button: its tickets button, or, once it has sold out, the same
  # link drawn quietly (an outline, gray words), so it never looks like
  # there is something to purchase.
  def email_show_button(row)
    return email_button(row[:button], row[:url]) unless row[:sold_out]
    return "".html_safe if row[:url].blank?

    helpers.link_to(row[:button], row[:url], class: "button-quiet",
                                             style: "display:inline-block;padding:8px 16px;border:1px solid #d1d5db;border-radius:8px;background-color:#ffffff;color:#6b7280;font-weight:600;font-size:14px;text-decoration:none")
  end

  # `@canvas` is the editor's own drawing of the email (FollowerMailer#canvas):
  # the same blocks through the same templates, with every block kept (one
  # with nothing to draw yet is drawn as an empty place to fill), and
  # fill-ins left as they were typed, since the words are edited in place.
  def block_views(email)
    EmailBlocks.for(email).filter_map do |block|
      next if block["plan"].present? && block["plan"] != @reader_plan && !@canvas

      view = send(:"#{block['type']}_view", block)
      if @canvas
        # A template in the builder (NewsletterTemplateBuilder) says what an
        # empty place reads, which blocks are always one, and the line
        # under a block that is drawn with today's dates.
        view = nil if block["canvas_box"]
        view ||= { empty: true, label: block["canvas_label"], note: block["canvas_note"] }
        view = view.merge(caption: block["canvas_caption"]) if block["canvas_caption"] && !view[:empty]
      end
      view&.merge(type: block["type"], id: block["id"])
    end
  end

  # --- one per kind of block ---

  def heading_view(block)
    text = fill_text(block["text"])
    text.present? || @canvas ? { text: text } : nil
  end

  def text_view(block)
    html = block["html"].to_s
    # The canvas draws the words as they are kept, to be edited in place.
    return { html: html } if @canvas
    return nil if helpers.strip_tags(html).squish.blank? && !html.include?("<img")

    { html: tag_links(fill_html(html)) }
  end

  def image_view(block)
    url = image_url_for(block["image_id"])
    url ? { url: url, alt: block["alt"].to_s, link: tagged(block["url"]), width: image_width_for(block["image_id"]) } : nil
  end

  def button_view(block)
    url = block["feature"].present? ? feature_url(block["feature"]) : tagged(fill_url(block["url"]))
    block["label"].present? && url.present? ? { label: fill_text(block["label"]), url: url } : nil
  end

  # One show, large: its poster, tagline, description, this date and the
  # others coming, and its tickets button.
  def show_view(block)
    show = own_shows([ block["show_id"] ]).first
    return nil unless show

    row = show_block(show)
    production = show.production
    layout = block["layout"].to_s.presence_in(EmailBlocks::SHOW_LAYOUTS.keys) || "top"
    parts = block.key?("parts") ? Array(block["parts"]) : EmailBlocks::SHOW_PARTS_BEFORE
    # A poster has two sizes (Poster, Show#poster): the small one is enough
    # beside the words, the large one when it leads the block.
    size = layout == "beside" ? :small : :large
    poster = layout == "none" ? nil : (show.safe_poster_variant(size) || production.safe_poster_variant(size))
    others = production.shows.where(canceled: false).where("date_and_time > ?", Time.current).where.not(id: show.id).order(:date_and_time).limit(5).to_a
    # The description is the show's own, unless it was changed for this email.
    own_words = block["description"].to_s.strip
    description = own_words.present? ? fill_text(own_words) : helpers.truncate(plain_words(show.effective_description), length: 420, separator: " ")
    facts = row[:facts]
    button = block["button"].to_s.strip
    row.merge(
      layout: layout,
      poster_url: poster ? Rails.application.routes.url_helpers.rails_representation_url(poster, **default_url_options) : nil,
      tagline: parts.include?("tagline") ? show.effective_tagline.to_s : "",
      description: parts.include?("description") ? description : "",
      # Counted as this copy is drawn: the price and the seats left are what
      # they are when the email goes out, never when it was written.
      facts_line: [ (facts&.price if parts.include?("price")), (facts&.seats_words if parts.include?("seats")) ].compact_blank.join(" · ").presence,
      button: button.present? && !row[:sold_out] ? fill_text(button) : row[:button],
      when: show.date_and_time.strftime("%A, %B %-d · %-l:%M %p"),
      also: also_line(others),
      words: fill_text(block["words"])
    )
  end

  def shows_view(block)
    ids = block["mode"] == "upcoming" ? EmailBlocks.upcoming_show_ids(@follower_email, block["days"]) : block["show_ids"]
    rows = own_shows(ids).map { |show| show_block(show) }
    # layout: a list (nil), or "two" or "three" across (EmailShowsRule).
    rows.any? ? { heading: fill_text(block["heading"]), rows: rows, layout: block["layout"].to_s.presence_in(%w[two three]) } : nil
  end

  def course_view(block)
    offering = @organization && CourseOffering.joins(:production).includes(:production)
                                              .find_by(id: block["course_offering_id"], productions: { organization_id: @organization.id })
    return nil unless offering

    sessions = offering.sessions.to_a
    first, last = sessions.first&.date_and_time, sessions.last&.date_and_time
    dates = if first && last && first.to_date != last.to_date then "#{first.strftime('%b %-d')} to #{last.strftime('%b %-d')}"
    elsif first then first.strftime("%A, %B %-d · %-l:%M %p")
    end
    poster = offering.production.safe_poster_variant(:small)
    {
      # Pay what you can is named, never its minimum (Tim, 2026-12-24).
      title: offering.title, subtitle: offering.subtitle.to_s, dates: dates,
      price: offering.pay_what_you_can? ? TicketTier::PWYC_NAME : offering.formatted_current_price,
      poster_url: poster ? Rails.application.routes.url_helpers.rails_representation_url(poster, **default_url_options) : nil,
      url: offering.accepting_registrations? ? with_campaign(course_shortlink_url(code: offering.short_code, **default_url_options)) : nil
    }
  end

  # A code that is already applied when the reader lands on the date's page.
  def discount_view(block)
    return nil if block["code"].blank?

    show = own_shows([ block["show_id"] ]).first
    sold = show && FollowerEmailTickets.for(show, @organization)
    url = if sold&.cocoscout?
      with_campaign(tickets_event_url(org: sold.profile.slug, event: sold.listing.slug, code: block["code"], **default_url_options))
    end
    { code: block["code"], words: fill_text(block["words"]), url: url,
      title: show ? (show.secondary_name.presence || show.production.name) : nil }
  end

  def quote_view(block)
    block["text"].present? ? { text: fill_text(block["text"]), by: block["by"].to_s } : nil
  end

  def divider_view(_block) = {}

  def social_view(block)
    links = []
    if @organization
      links << [ "Website", @organization.email_website_url ] if @organization.email_website_url.present?
      links << [ "Instagram", "https://instagram.com/#{@organization.email_instagram.to_s.delete('@')}" ] if @organization.email_instagram.present?
    end
    { "facebook" => "Facebook", "tiktok" => "TikTok", "youtube" => "YouTube", "bluesky" => "Bluesky" }.each do |field, label|
      links << [ label, block[field] ] if block[field].present?
    end
    links.any? ? { links: links } : nil
  end

  # A button to join one of the sender's lists (a contractor's, say), on its
  # sign-up page.
  def follow_view(block)
    list = @organization&.mailing_lists&.active&.find_by(id: block["list_id"])
    url = list && FollowerSignup.url_for(list, **default_url_options)
    return nil unless url

    { label: block["label"].presence || "Follow #{FollowerSignup.name_for(list)}", url: url }
  end

  # --- The Scouting Report's own ---

  def masthead_view(block)
    { issue: fill_text(block["issue"]) }
  end

  def feature_view(block)
    url = block["feature"].present? ? feature_url(block["feature"]) : fill_url(block["url"])
    { image_url: image_url_for(block["image_id"]), alt: block["alt"].to_s, heading: fill_text(block["heading"]),
      html: fill_html(block["html"].to_s), label: block["label"].to_s, url: url }
  end

  def also_new_view(block)
    items = Array(block["items"]).map { |item| fill_text(item) }.compact_blank
    items.any? ? { heading: fill_text(block["heading"]), items: items } : nil
  end

  # --- shared ---

  def own_shows(ids)
    ids = Array(ids).map(&:to_i).select(&:positive?)
    return [] if ids.empty? || @organization.nil?

    found = Show.joins(:production).where(productions: { organization_id: @organization.id }, id: ids)
                .includes(:production, :ticket_listing).index_by(&:id)
    ids.filter_map { |id| found[id] }
  end

  # "Also on Friday, December 12 and Saturday, December 13." Dates in words,
  # never how many there are.
  def also_line(shows)
    return nil if shows.empty?

    days = shows.first(4).map { |show| show.date_and_time.strftime("%A, %B %-d") }.uniq
    "Also on #{days.to_sentence}#{', and more dates' if shows.size > 4}."
  end

  def image_url_for(image_id)
    return nil if image_id.blank?

    attachment = @follower_email.images.attachments.find { |image| image.blob_id == image_id.to_i }
    return nil unless attachment&.blob&.variable?

    Rails.application.routes.url_helpers.rails_representation_url(attachment.variant(resize_to_limit: [ 1200, 1800 ]), **default_url_options)
  rescue ActiveStorage::InvariableError
    nil
  end

  # How wide the picture itself is, when that is known, so a small one is
  # drawn at its own size.
  def image_width_for(image_id)
    attachment = @follower_email.images.attachments.find { |image| image.blob_id == image_id.to_i }
    attachment&.blob&.metadata&.dig("width").to_i.then { |width| width.positive? ? width : nil }
  end

  # Formatted words as plain ones: a space where a paragraph or line ended,
  # and "&" as itself (the template escapes it once, as it draws).
  def plain_words(html)
    spaced = html.to_s.gsub(%r{</(p|div|li|h[1-6]|blockquote)>|<br\s*/?>}i, " ")
    CGI.unescapeHTML(helpers.strip_tags(spaced)).squish
  end

  # Fill-ins in plain words (escaped as they are drawn) and in a text
  # block's HTML (escaped here).
  def fill_text(value)
    return value.to_s if @canvas

    value.to_s.gsub(FILL_IN) { fill_value(Regexp.last_match(1), Regexp.last_match(2)) }
  end

  def fill_html(html)
    return html.to_s if @canvas

    html.to_s.gsub(FILL_IN) { ERB::Util.html_escape(fill_value(Regexp.last_match(1), Regexp.last_match(2))) }
  end

  def fill_url(url)
    url.to_s.gsub(FILL_IN) { fill_value(Regexp.last_match(1), Regexp.last_match(2)) }
  end

  def fill_value(name, fallback)
    value = (@fill || {})[name]
    return value.to_s if value.present?
    return fallback.to_s if fallback.present?

    EmailFillIns::DEFAULTS.fetch(name, "")
  end

  def tagged(url)
    url.to_s.include?("/tickets/") ? with_campaign(url) : url.to_s.presence
  end

  # The Scouting Report: a feature inside the reader's own organization.
  def feature_url(key)
    path = ScoutingReport::FEATURES.dig(key, 1)
    path ? ScoutingReport.feature_url(path, @reader_organization, **default_url_options) : nil
  end
end
