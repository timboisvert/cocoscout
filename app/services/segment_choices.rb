# frozen_string_literal: true

# What the segment builder offers in its boxes, for one organization: the
# menu of rules (SegmentRules::TYPES, grouped), and the organization's own
# productions, courses, kinds of show, contractors, lists, kinds of ticket,
# discount codes, sent emails, and other segments. Handed to the builder as
# one JSON value (segment_builder_controller.js).
class SegmentChoices
  # What each rule's row shows after its first box, in order. "words:..."
  # is plain text between two boxes.
  PARTS = {
    "bought" => %w[target when], "never_bought" => %w[target when],
    "has_ticket" => %w[target], "no_ticket" => %w[target],
    "times_at_least" => [ "count", "words:times, to", "target", "when" ],
    "first_bought" => %w[when], "last_bought" => %w[when],
    "spent_at_least" => [ "dollars", "words:on tickets", "when" ],
    "bought_tier" => %w[tier], "party_at_least" => [ "count", "words:or more" ], "used_code" => %w[code],
    "checked_in" => %w[target when], "not_checked_in" => %w[target when],
    "registered_course" => %w[target when],
    "followed" => %w[when], "joined_from" => %w[kind], "on_list" => %w[list], "not_on_list" => %w[list],
    "sent_email" => %w[email when], "not_sent_email" => %w[email when], "opened" => %w[email when], "not_opened" => %w[email when],
    "clicked" => [ "link", "words:in", "email", "when" ], "bought_from_email" => %w[email],
    "opened_none_of_last" => [ "count", "words:emails" ],
    "in_team" => %w[who], "not_in_team" => %w[who], "in_segment" => %w[segment], "not_in_segment" => %w[segment]
  }.freeze
  WHEN_WORDS = { "ever" => "at any time", "within" => "in the last", "not_within" => "not in the last", "before" => "before",
                 "after" => "on or after", "since_last_email" => "since your last email" }.freeze
  TARGET_WORDS = { "any" => "any show", "production" => "the production", "show" => "one date of", "genre" => "any show of the kind",
                   "contractor" => "a contractor's shows", "list" => "a production on the list", "type" => "a production of the type" }.freeze
  COMING_WORDS = { "any" => "any date still coming", "production" => "a coming date of", "show" => "the date", "genre" => "a coming show of the kind",
                   "contractor" => "a contractor's coming shows" }.freeze
  COURSE_WORDS = { "any" => "any course", "production" => "the course" }.freeze
  KIND_WORDS = { "checkout" => "Your ticket checkout", "signup" => "Your sign-up page", "page" => "Your ticket page", "course" => "A course sign-up",
                 "manual" => "Added by hand", "paste" => "A pasted list", "upload" => "A spreadsheet", "contacts" => "Contacts",
                 "api" => "A connected tool", "shared" => "Another organization's ticket sales" }.freeze
  TEAM_WORDS = { "any" => "your cast, crew, or staff", "cast" => "your cast", "staff" => "your crew or staff" }.freeze
  PRODUCTION_TYPES = { "in_house" => "In-house", "third_party" => "Contracts", "course" => "Courses" }.freeze

  def self.date_label(show, zone)
    show.date_and_time.in_time_zone(zone).strftime("%A, %B %-d, %Y at %-l:%M %p")
  end

  # rule: the rule the builder opens with, so the dates it names have
  # their words. except_segment: the segment being changed, which can't be
  # put inside itself.
  def initialize(organization, rule: nil, except_segment: nil)
    @organization = organization
    @rule = rule || {}
    @except = except_segment
  end

  def to_h
    {
      menu: menu, types: types, whenWords: WHEN_WORDS, targetWords: TARGET_WORDS, comingWords: COMING_WORDS, courseWords: COURSE_WORDS,
      units: SegmentRules::UNITS, productionTypes: PRODUCTION_TYPES,
      productions: productions, genres: genres, contractors: contractors, lists: lists, tiers: tiers, codes: codes, emails: emails,
      segments: segments, kinds: KIND_WORDS.map { |value, label| { value: value, label: label } },
      teams: TEAM_WORDS.map { |value, label| { value: value, label: label } }, shows: shows
    }
  end

  private

  # The menu behind the first box of every rule: groups, each with its
  # rules and what each is about.
  def menu
    SegmentRules::GROUPS.map do |key, label|
      { label: label, items: SegmentRules::TYPES.select { |_, spec| spec[:group] == key }.map { |type, spec| { type: type, label: spec[:label], hint: spec[:hint] } } }
    end
  end

  def types
    SegmentRules::TYPES.to_h do |type, spec|
      [ type, { label: spec[:label], parts: PARTS.fetch(type), targets: spec[:target], whens: spec[:when], whenDefault: spec[:when_default],
                count: spec[:count], dollars: spec[:dollars], coming: type.in?(%w[has_ticket no_ticket]), courses: spec[:courses] || false } ]
    end
  end

  def productions
    @organization.productions.order(Arel.sql("LOWER(productions.name)")).pluck(:id, :name, :production_type)
                 .map { |id, name, type| { id: id, name: name, type: type } }
  end

  # Only the kinds of show the organization has, and any a rule already names.
  def genres
    used = @organization.productions.where.not(genre: nil).distinct.pluck(:genre)
    named = []
    SegmentRules.each_condition(@rule) { |condition, _| named << condition["target"].to_s.delete_prefix("genre:") if condition["target"].to_s.start_with?("genre:") }
    ProductionGenres.keys.select { |key| (used + named).include?(key) }.map { |key| { value: key, label: ProductionGenres.label(key) } }
  end

  def contractors
    @organization.contractors.where(id: Contract.where(organization_id: @organization.id).where.not(production_id: nil).select(:contractor_id))
                 .order(Arel.sql("LOWER(contractors.name)")).pluck(:id, :name).map { |id, name| { value: id, label: name } }
  end

  def lists
    @organization.mailing_lists.active.main_first.pluck(:id, :name).map { |id, name| { value: id, label: name } }
  end

  # Kinds of ticket by name: each date has its own, so "VIP" is every
  # date's VIP.
  def tiers
    names = TicketTier.where(ticket_listing_id: @organization.ticket_listings.select(:id)).where(archived_at: nil, put_away: false)
                      .distinct.order(:name).limit(300).pluck(:name)
    names.uniq { |name| name.downcase }.map { |name| { value: name, label: name } }
  end

  def codes
    @organization.ticket_discount_codes.order(:code).limit(300).pluck(:id, :code).map { |id, code| { value: id, label: code } }
  end

  def emails
    zone = @organization.time_zone.presence || "Central Time (US & Canada)"
    @organization.follower_emails.sent_or_sending.limit(100).pluck(:id, :subject, :sent_at).map do |id, subject, sent_at|
      { value: id, label: [ subject.presence || "(no subject)", sent_at&.in_time_zone(zone)&.strftime("%B %-d, %Y") ].compact.join(" · ") }
    end
  end

  def segments
    scope = @organization.segments
    scope = scope.where.not(id: @except.id) if @except&.persisted?
    scope.order(Arel.sql("LOWER(segments.name)")).pluck(:id, :name).map { |id, name| { value: id, label: name } }
  end

  # { show id => { label:, production: } } for the dates the rule names.
  def shows
    ids = []
    SegmentRules.each_condition(@rule) do |condition, _|
      [ condition["target"], condition["link"] ].each { |value| ids << value.to_s.delete_prefix("show:").to_i if value.to_s.start_with?("show:") }
    end
    return {} if ids.empty?

    zone = @organization.time_zone.presence || "Central Time (US & Canada)"
    Show.joins(:production).where(productions: { organization_id: @organization.id }, id: ids)
        .to_h { |show| [ show.id, { label: self.class.date_label(show, zone), production: show.production_id } ] }
  end
end
