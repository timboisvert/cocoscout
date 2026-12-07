# frozen_string_literal: true

# What a newsletter is made of (newsletters plan, step 4): a list of blocks
# the composer adds, drags, and removes. Each is a small hash kept on the
# email (`follower_emails.blocks`), with an id, a type, and that type's own
# fields. This is the one place that says which blocks exist, cleans what the
# composer posts, and reads an email written before blocks (its words, then
# its shows) as blocks.
#
# The Scouting Report, CocoScout's own newsletter, is built from the same
# list with its own kinds (SCOUTING).
module EmailBlocks
  NEWSLETTER = %w[heading text image button show shows course discount quote divider social follow].freeze
  SCOUTING = %w[masthead feature also_new heading text image button divider].freeze

  # What the composer calls each, and the line under it in "Add a block".
  LABELS = {
    "heading" => [ "Heading", "A line in large type" ],
    "text" => [ "Text", "Your own words" ],
    "image" => [ "Image", "A picture, with a link if you like" ],
    "button" => [ "Button", "One link, drawn as a button" ],
    "show" => [ "A show", "Its poster, tagline, description, date, and tickets button" ],
    "shows" => [ "Several shows", "Dates you pick, or everything coming up" ],
    "course" => [ "A course", "Its name, dates, price, and sign-up button" ],
    "discount" => [ "Discount code", "A code that is applied when the button is clicked" ],
    "quote" => [ "Quote", "A line someone said, and who said it" ],
    "divider" => [ "Divider", "A thin line between two parts" ],
    "social" => [ "Social links", "Your website and social pages" ],
    "follow" => [ "Follow button", "A button to join one of your mailing lists" ],
    "masthead" => [ "Masthead", "The Scouting Report's own top, with Coco" ],
    "feature" => [ "Feature", "A picture, a heading, a few words, and a button" ],
    "also_new" => [ "Also new", "A short list of smaller things" ]
  }.freeze

  # Words a text block may carry. Everything else is stripped as it is saved.
  TEXT_TAGS = %w[p br strong b em i u s del a ul ol li h2 h3 blockquote div pre].freeze
  TEXT_ATTRIBUTES = %w[href].freeze

  # "A show": where its poster sits, and what is drawn with it. A block
  # written before these settings has neither, and reads as the poster on
  # top with the tagline and description (SHOW_PARTS_BEFORE).
  SHOW_LAYOUTS = { "beside" => "Poster beside", "top" => "Poster on top", "none" => "No poster" }.freeze
  SHOW_PARTS = { "tagline" => "Tagline", "description" => "Description", "price" => "Price", "seats" => "Seats left" }.freeze
  SHOW_PARTS_BEFORE = %w[tagline description].freeze

  SHOWS_MODES = %w[pick upcoming].freeze
  SHOWS_DAYS = [ 30, 60, 90 ].freeze
  SOCIAL_FIELDS = %w[facebook tiktok youtube bluesky].freeze
  # The Scouting Report: a paragraph for readers on one plan only.
  PLANS = %w[producer pro].freeze

  module_function

  def kinds_for(email)
    email.scouting_report? ? SCOUTING : NEWSLETTER
  end

  def new_id = SecureRandom.hex(4)

  # A fresh block of a type, as the composer's "Add a block" starts it.
  def blank(type)
    { "id" => new_id, "type" => type }
  end

  # What the composer posted, as the list the email keeps: only known types,
  # in the order given, each with only its own fields, cleaned.
  #   posted: { "<id>" => { "type" => "text", "html" => "..." }, ... }
  #   order:  [ "<id>", ... ]
  def clean(email, posted, order)
    posted = posted.respond_to?(:to_unsafe_h) ? posted.to_unsafe_h : posted.to_h
    allowed = kinds_for(email)
    # What a block made from a template carries that the composer doesn't
    # post (a marked spot, a lineup's layout): kept from the block as it is.
    held = Array(email.blocks).select { |block| block.is_a?(Hash) }.index_by { |block| block["id"].to_s }
    Array(order).map(&:to_s).uniq.filter_map do |id|
      fields = posted[id]
      next unless fields.is_a?(Hash) && allowed.include?(fields["type"].to_s)

      { "id" => id.gsub(/[^a-zA-Z0-9_-]/, "").first(24).presence || new_id, "type" => fields["type"].to_s }
        .merge(clean_fields(email, fields["type"].to_s, fields))
        .merge(NewsletterTemplateFill.carried(held[id], fields["type"].to_s, fields))
    end.first(60)
  end

  def clean_fields(email, type, fields)
    case type
    when "heading" then { "text" => line(fields["text"], 200) }
    when "text" then { "html" => text_html(fields["html"]) }.merge(plan_only(email, fields))
    when "image" then { "image_id" => image_id(email, fields["image_id"]), "alt" => line(fields["alt"], 250), "url" => link(fields["url"]) }
    when "button" then { "label" => line(fields["label"], 60), "url" => link(fields["url"]) }.merge(feature_key(email, fields))
    when "show" then { "show_id" => show_ids(email, [ fields["show_id"] ]).first, "words" => line(fields["words"], 600) }.merge(show_settings(fields))
    when "shows"
      mode = fields["mode"].to_s.presence_in(SHOWS_MODES) || "pick"
      { "heading" => line(fields["heading"], 120), "mode" => mode,
        "show_ids" => (mode == "pick" ? show_ids(email, fields["show_ids"]) : []),
        "days" => (fields["days"].to_i.presence_in(SHOWS_DAYS) || 30) }
    when "course" then { "course_offering_id" => course_id(email, fields["course_offering_id"]) }
    when "discount"
      { "code" => line(fields["code"], 40).upcase.gsub(/\s+/, ""), "show_id" => show_ids(email, [ fields["show_id"] ]).first,
        "words" => line(fields["words"], 300) }
    when "quote" then { "text" => line(fields["text"], 600), "by" => line(fields["by"], 120) }
    when "social" then SOCIAL_FIELDS.index_with { |field| link(fields[field]) }
    when "follow" then { "list_id" => list_id(email, fields["list_id"]), "label" => line(fields["label"], 60) }
    when "masthead" then { "issue" => line(fields["issue"], 80) }
    when "feature"
      { "image_id" => image_id(email, fields["image_id"]), "alt" => line(fields["alt"], 250), "heading" => line(fields["heading"], 160),
        "html" => text_html(fields["html"]), "label" => line(fields["label"], 60), "url" => link(fields["url"]) }
        .merge(feature_key(email, fields)).merge(plan_only(email, fields))
    when "also_new" then { "heading" => line(fields["heading"], 120), "items" => fields["items"].to_s.lines.map { |item| line(item, 240) }.compact_blank.first(12) }
    else {}
    end
  end

  # An email as blocks, whenever it was written. One from before blocks was
  # its words (ActionText) and then its shows; it reads as a text block and
  # a "several shows" block, and the composer keeps it that way from its
  # first save.
  def for(email)
    return email.blocks if email.blocks.present?

    legacy = []
    words = email.body&.body&.to_html.to_s
    legacy << { "id" => "words", "type" => "text", "html" => words, "legacy" => true } if words.present?
    ids = Array(email.show_ids).map(&:to_i)
    legacy << { "id" => "shows", "type" => "shows", "mode" => "pick", "show_ids" => ids, "days" => 30 } if ids.any?
    legacy
  end

  # Whether there is anything to send.
  def written?(email)
    self.for(email).any? do |block|
      case block["type"]
      when "text" then ActionController::Base.helpers.strip_tags(block["html"].to_s).squish.present?
      when "divider" then false
      else true
      end
    end
  end

  # Every show a block names, for "already has tickets to the shows in this
  # email" and for what the email sold.
  def show_ids_in(email)
    self.for(email).flat_map do |block|
      case block["type"]
      when "show", "discount" then [ block["show_id"] ]
      when "shows" then block["mode"] == "upcoming" ? upcoming_show_ids(email, block["days"]) : Array(block["show_ids"])
      else []
      end
    end.compact.map(&:to_i).uniq
  end

  def upcoming_show_ids(email, days)
    return [] unless email.organization

    Show.joins(:production).where(productions: { organization_id: email.organization_id }, canceled: false)
        .where(date_and_time: Time.current..(Time.current + days.to_i.clamp(1, 120).days)).order(:date_and_time).limit(12).pluck(:id)
  end

  # --- cleaning ---

  def line(value, max)
    value.to_s.gsub(/\s+/, " ").strip.first(max)
  end

  def text_html(value)
    # The editor's one heading is an h1; in an email it is the size below.
    words = value.to_s.first(60_000).gsub(%r{<(script|style)\b.*?</\1\s*>}im, "").gsub(%r{<(/?)h1\b}i, '<\\1h2')
    cleaned = ActionController::Base.helpers.sanitize(words, tags: TEXT_TAGS, attributes: TEXT_ATTRIBUTES)
    # A link is kept only when it goes somewhere a reader's mail app may open.
    cleaned.to_s.gsub(/href="([^"]*)"/) { link(CGI.unescapeHTML(Regexp.last_match(1))).present? ? Regexp.last_match(0) : 'href="#"' }
  end

  # An address a button or picture may link to: a web page or an email
  # address, and nothing else. A fill-in in it (the Scouting Report's
  # {{organization_url}}) stays as written.
  def link(value)
    url = value.to_s.strip.first(2000)
    return "" if url.blank?
    return url if url.match?(/\A\{\{\s*[a-z_]+\s*\}\}/)

    url = "https://#{url}" unless url.match?(%r{\A[a-z][a-z0-9+.-]*:}i)
    url.match?(%r{\A(https?://|mailto:)}i) ? url : ""
  end

  # A show block's own settings, each kept only when it was given, so a
  # block saved without them stays as it was. `parts` may be an empty list
  # (nothing ticked), which is why it is read by its presence.
  def show_settings(fields)
    settings = {}
    layout = fields["layout"].to_s.presence_in(SHOW_LAYOUTS.keys)
    settings["layout"] = layout if layout
    settings["parts"] = SHOW_PARTS.keys & Array(fields["parts"]).map(&:to_s) if fields.key?("parts")
    button = line(fields["button"], 60)
    settings["button"] = button if button.present?
    description = fields["description"].to_s.gsub(/[ \t]+/, " ").strip.first(1500)
    settings["description"] = description if description.present?
    settings
  end

  def image_id(email, value)
    id = value.to_i
    id.positive? && email.images.blobs.exists?(id: id) ? id : nil
  end

  # Only this organization's own shows, in the order given.
  def show_ids(email, values)
    ids = Array(values).map(&:to_i).select(&:positive?).uniq.first(30)
    return [] if ids.empty? || email.organization.nil?

    found = Show.joins(:production).where(productions: { organization_id: email.organization_id }, id: ids).pluck(:id)
    ids & found
  end

  def course_id(email, value)
    return nil unless email.organization

    CourseOffering.joins(:production).where(productions: { organization_id: email.organization_id }).where(id: value.to_i).pick(:id)
  end

  def list_id(email, value)
    return nil unless email.organization

    email.organization.mailing_lists.active.where(id: value.to_i).pick(:id)
  end

  def plan_only(email, fields)
    email.scouting_report? ? { "plan" => fields["plan"].to_s.presence_in(PLANS).to_s } : {}
  end

  # The Scouting Report: a button that opens a feature inside the reader's
  # own organization (ScoutingReport::FEATURES), instead of one address for
  # everyone.
  def feature_key(email, fields)
    email.scouting_report? ? { "feature" => fields["feature"].to_s.presence_in(ScoutingReport::FEATURES.keys).to_s } : {}
  end
end
