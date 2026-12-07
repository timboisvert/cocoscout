# frozen_string_literal: true

# A segment's rule (SegmentRules) read back as one plain sentence:
#
#   Bought tickets to a variety or cabaret show in the last 12 months, and
#   either opened an email in the last 60 days or started following you in
#   the last 30 days, and has no ticket to Boylesque on Saturday, January 9.
#
# Rules around a group of three or more are set apart with semicolons.
#
# `to_s` is the sentence; `summary` is the same without the full stop, for a
# table cell; `phrase(node)` is one part of it, for the builder's bars.
class SegmentSentence
  EVERYONE = "Everyone following you"
  GENRE_SHOWS = { "sketch" => "a sketch comedy show", "improv" => "an improv show", "standup" => "a standup show",
                  "theater" => "a theater show", "variety" => "a variety or cabaret show", "other" => "a show of another kind" }.freeze
  GENRE_PLURALS = { "sketch" => "sketch comedy shows", "improv" => "improv shows", "standup" => "standup shows",
                    "theater" => "theater shows", "variety" => "variety or cabaret shows", "other" => "shows of another kind" }.freeze

  # names: a Names another sentence already filled, so a page of segments
  # looks each production up once.
  def initialize(organization, rule, names: nil, today: Date.current)
    @organization = organization
    @rule = SegmentRules.clean(rule)
    @names = names || Names.new(organization)
    @today = today
  end

  def to_s = "#{summary}."

  def summary
    nodes = Array(@rule["conditions"])
    parts = nodes.filter_map { |node| phrase(node) }
    return EVERYONE if parts.empty?

    # A group of three or more is a list with commas of its own, so the
    # rules around it are set apart with semicolons.
    mark = nodes.any? { |node| long_list?(node) } ? ";" : ","
    sentence = parts.join(@rule["match"] == "any" ? "#{mark} or " : "#{mark} and ")
    sentence[0].upcase + sentence[1..]
  end

  # One condition or group in words, starting in lower case.
  def phrase(node, depth = 0)
    return condition_phrase(node) unless SegmentRules.group?(node)

    parts = Array(node["conditions"]).filter_map { |child| phrase(child, depth + 1) }
    return nil if parts.empty?
    return parts.first if parts.one?

    words = if node["match"] == "any"
      "either #{list(parts, 'or')}"
    elsif parts.size == 2
      "both #{parts.first} and #{parts.last}"
    else
      "all of these: #{list(parts, 'and')}"
    end
    depth.positive? ? "(#{words})" : words
  end

  # The same, starting with a capital, for a label.
  def label(node)
    words = phrase(node).to_s
    words.present? ? words[0].upcase + words[1..] : ""
  end

  private

  def long_list?(node)
    return false unless SegmentRules.group?(node)

    children = Array(node["conditions"])
    children.size >= 3 || children.any? { |child| long_list?(child) }
  end

  def list(parts, joiner)
    parts.size == 2 ? "#{parts.first} #{joiner} #{parts.last}" : "#{parts[0..-2].join(', ')}, #{joiner} #{parts.last}"
  end

  def condition_phrase(condition)
    case condition["type"]
    when "bought" then "bought tickets to #{target(condition['target'])}#{stretch(condition)}"
    when "never_bought"
      condition["when"].in?([ nil, "ever" ]) ? "never bought tickets to #{target(condition['target'])}" : "did not buy tickets to #{target(condition['target'])}#{stretch(condition)}"
    when "has_ticket" then "has a ticket to #{coming(condition['target'])}"
    when "no_ticket" then "has no ticket to #{coming(condition['target'])}"
    when "times_at_least" then "bought tickets to #{condition['count'].to_i} or more #{several(condition['target'])}#{stretch(condition)}"
    when "first_bought"
      condition["when"] == "within" ? "bought tickets for the first time#{stretch(condition)}" : "first bought tickets#{stretch(condition)}"
    when "last_bought"
      condition["when"] == "not_within" ? "bought tickets before, and not#{stretch(condition.merge('when' => 'within'))}" : "last bought tickets#{stretch(condition)}"
    when "spent_at_least" then "spent at least #{dollars(condition['dollars'])} on tickets#{stretch(condition)}"
    when "bought_tier" then "bought #{article(condition['tier'])} #{condition['tier']} ticket"
    when "party_at_least" then "bought tickets for a party of #{condition['count'].to_i} or more"
    when "used_code"
      condition["code"] == "any" ? "used a discount code" : "used the discount code #{@names.code(condition['code']) || 'that no longer exists'}"
    when "checked_in" then "was checked in at the door for #{target(condition['target'])}#{stretch(condition)}"
    when "not_checked_in" then "had a ticket to #{target(condition['target'])}#{stretch(condition)} and was not checked in"
    when "registered_course"
      "registered for #{condition['target'] == 'any' ? 'a course' : target(condition['target'])}#{stretch(condition)}"
    when "followed"
      condition["when"] == "since_last_email" ? "started following you after the last email you sent" : "started following you#{stretch(condition)}"
    when "joined_from" then "joined from #{SegmentRules::JOINED_FROM.fetch(condition['kind'].to_s, 'somewhere else')}"
    when "on_list" then "is on #{list_name(condition['list_id'])}"
    when "not_on_list" then "is not on #{list_name(condition['list_id'])}"
    when "sent_email" then "was sent #{email(condition)}#{stretch(condition)}"
    when "not_sent_email" then not_sent(condition)
    when "opened" then "opened #{email(condition)}#{stretch(condition)}"
    when "not_opened" then not_opened(condition)
    when "clicked" then clicked(condition)
    when "bought_from_email" then "bought tickets from #{email(condition)}"
    when "opened_none_of_last" then opened_none(condition["count"].to_i)
    when "in_team" then "is #{team(condition['who'])}"
    when "not_in_team" then "is not #{team(condition['who'])}"
    when "in_segment" then "is in #{segment_name(condition['segment_id'])}"
    when "not_in_segment" then "is not in #{segment_name(condition['segment_id'])}"
    end
  end

  # ---- what a rule names ----

  def target(target)
    kind, id = target.to_s.split(":", 2)
    case kind
    when "production" then @names.production(id) || "a production that no longer exists"
    when "show" then show_words(id)
    when "genre" then GENRE_SHOWS[id] || "a show"
    when "contractor" then (name = @names.contractor(id)) ? "one of #{possessive(name)} shows" : "a contractor's shows"
    when "list" then (name = @names.list(id)) ? "any of #{name}" : "a list's productions"
    when "type" then { "third_party" => "a contract production", "course" => "a course" }.fetch(id, "an in-house production")
    else "any show"
    end
  end

  # The same, for a date that is still coming.
  def coming(target)
    kind, id = target.to_s.split(":", 2)
    case kind
    when "production" then "a coming date of #{@names.production(id) || 'a production that no longer exists'}"
    when "show" then show_words(id)
    when "genre" then "#{GENRE_SHOWS[id] || 'a show'} that is still coming"
    when "contractor" then (name = @names.contractor(id)) ? "one of #{possessive(name)} coming shows" : "a contractor's coming shows"
    when "list", "type" then "#{target(target)} that is still coming"
    else "any date that is still coming"
    end
  end

  # The same, for a count of them ("3 or more ...").
  def several(target)
    kind, id = target.to_s.split(":", 2)
    case kind
    when "production" then "dates of #{@names.production(id) || 'a production that no longer exists'}"
    when "genre" then GENRE_PLURALS[id] || "shows"
    when "contractor" then (name = @names.contractor(id)) ? "of #{possessive(name)} shows" : "of a contractor's shows"
    when "list" then (name = @names.list(id)) ? "shows from #{name}" : "shows"
    when "type" then { "third_party" => "contract productions' shows", "course" => "courses" }.fetch(id, "in-house shows")
    else "shows"
    end
  end

  def show_words(id)
    show = @names.show(id)
    show ? "#{show[:name]} on #{full_day(show[:at])}" : "a date that no longer exists"
  end

  # "Saturday, January 9", with the year when it isn't the one a reader
  # would take for granted.
  def full_day(time)
    time = time.in_time_zone(@organization.time_zone.presence || Time.zone.name)
    date = time.to_date
    near = date.year == @today.year || (date > @today && date < @today + 180)
    time.strftime(near ? "%A, %B %-d" : "%A, %B %-d, %Y")
  end

  def plain_day(value)
    date = Date.iso8601(value.to_s) rescue nil
    date ? date.strftime("%B %-d, %Y") : "a date"
  end

  def stretch(condition)
    case condition["when"]
    when "within" then " in the last #{amount(condition)}"
    when "not_within" then " not in the last #{amount(condition)}"
    when "before" then " before #{plain_day(condition['date'])}"
    when "after" then " on or after #{plain_day(condition['date'])}"
    else ""
    end
  end

  def amount(condition)
    count = [ condition["amount"].to_i, 1 ].max
    unit = (condition["unit"].presence_in(SegmentRules::UNITS) || "days").singularize
    count == 1 ? unit : "#{count} #{unit.pluralize}"
  end

  def dollars(value) = "$#{ActiveSupport::NumberHelper.number_to_delimited(value.to_i)}"

  def article(word) = word.to_s.match?(/\A[aeiou]/i) ? "an" : "a"

  def possessive(name) = name.end_with?("s") ? "#{name}'" : "#{name}'s"

  def list_name(id)
    name = @names.list(id)
    name ? "the #{name} list" : "a list that no longer exists"
  end

  def segment_name(id)
    name = @names.segment(id)
    name ? "the segment “#{name}”" : "a segment that no longer exists"
  end

  def team(who)
    { "cast" => "in your cast", "staff" => "on your crew or staff" }.fetch(who.to_s, "in your cast, crew, or staff")
  end

  # ---- emails ----

  def one_email?(condition) = condition["email"] != "any"

  def subject(condition)
    name = @names.email(condition["email"])
    name ? "“#{name}”" : "an email that no longer exists"
  end

  def email(condition) = one_email?(condition) ? subject(condition) : "an email"

  def not_sent(condition)
    return "was not sent #{subject(condition)}" if one_email?(condition)

    condition["when"].in?([ nil, "ever" ]) ? "was never sent an email" : "was not sent an email#{stretch(condition)}"
  end

  def not_opened(condition)
    return "was sent #{subject(condition)} and did not open it" if one_email?(condition)

    condition["when"].in?([ nil, "ever" ]) ? "was sent at least one email and never opened one" : "was sent at least one email#{stretch(condition)} and opened none of them"
  end

  def clicked(condition)
    kind, id = condition["link"].to_s.split(":", 2)
    what = kind == "show" ? "the button for #{show_words(id)}" : "a link"
    "clicked #{what} in #{email(condition)}#{stretch(condition)}"
  end

  def opened_none(count)
    count <= 1 ? "was sent at least one email and did not open the last one" : "was sent at least #{count} emails and opened none of the last #{count}"
  end

  # The names a sentence needs, each read once.
  class Names
    def initialize(organization)
      @organization = organization
      @found = Hash.new { |hash, key| hash[key] = {} }
    end

    def production(id) = fetch(:production, id) { @organization.productions.where(id: id).pick(:name) }
    def contractor(id) = fetch(:contractor, id) { @organization.contractors.where(id: id).pick(:name) }
    def list(id) = fetch(:list, id) { @organization.mailing_lists.where(id: id).pick(:name) }
    def segment(id) = fetch(:segment, id) { @organization.segments.where(id: id).pick(:name) }
    def code(id) = fetch(:code, id) { @organization.ticket_discount_codes.where(id: id).pick(:code) }

    def email(id)
      fetch(:email, id) do
        row = @organization.follower_emails.newsletters.where(id: id).pick(:id, :subject)
        row && (row.last.presence || "(no subject)")
      end
    end

    # { name:, at: } for one of the organization's dates.
    def show(id)
      fetch(:show, id) do
        show = Show.joins(:production).includes(:production).where(productions: { organization_id: @organization.id }).find_by(id: id)
        show && { name: show.secondary_name.presence || show.production.name, at: show.date_and_time }
      end
    end

    private

    def fetch(kind, id)
      return nil if id.blank?

      @found[kind].fetch(id.to_i) { @found[kind][id.to_i] = yield }
    end
  end
end
