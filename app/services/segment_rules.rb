# frozen_string_literal: true

# What a segment's rule can hold (Segment, SegmentQuery, SegmentSentence,
# and the builder all read this one list).
#
# A rule is a tree. A group has "match" ("all" or "any") and "conditions";
# each of those is one condition or another group, two groups deep at most:
#
#   { "match" => "all",
#     "conditions" => [
#       { "type" => "bought", "target" => "genre:variety", "when" => "within", "amount" => 12, "unit" => "months" },
#       { "match" => "any", "conditions" => [
#         { "type" => "opened", "email" => "any", "when" => "within", "amount" => 60, "unit" => "days" },
#         { "type" => "followed", "when" => "within", "amount" => 30, "unit" => "days" } ] },
#       { "type" => "no_ticket", "target" => "show:812" } ] }
#
# A rule saved before groups existed has the same shape with no groups in
# it, so it reads unchanged. An empty rule is everyone following.
#
# What a condition carries, by "type":
#
#   target   "any" | "production:ID" | "show:ID" | "genre:KEY" | "contractor:ID"
#            (and, from older rules, "list:ID" and "type:in_house|third_party")
#   when     "ever" | "within" (the last "amount" "unit") | "before" "date" | "after" "date"
#            also "not_within" (last_bought) and "since_last_email" (followed)
#   count, dollars, tier, code, kind, list_id, email, link, who, segment_id
module SegmentRules
  MAX_GROUP_DEPTH = 2
  UNITS = %w[days weeks months years].freeze
  TARGET_KINDS = %w[any production show genre contractor list type].freeze
  # FollowerSource kinds a rule can name, with the words for each.
  JOINED_FROM = {
    "checkout" => "your ticket checkout", "signup" => "your sign-up page", "page" => "your ticket page",
    "course" => "a course sign-up", "manual" => "being added by hand", "paste" => "a pasted list",
    "upload" => "a spreadsheet", "contacts" => "Contacts", "api" => "a connected tool",
    "shared" => "another organization's ticket sales", "added_by_share" => "a producer"
  }.freeze
  TEAMS = { "any" => "your cast, crew, or staff", "cast" => "your cast", "staff" => "your crew or staff" }.freeze

  # type => what it carries. :target lists the kinds of target it takes;
  # :when lists the stretches of time; the rest are plain values. :opposite
  # is the same rule turned around, when the menu offers one.
  TYPES = {
    # Tickets
    "bought" => { group: "tickets", label: "Bought tickets to", hint: "a show, a date, a kind of show, or a contractor's shows",
                  target: %w[any production show genre contractor], when: %w[ever within before after] },
    "never_bought" => { group: "tickets", label: "Never bought tickets to", hint: "the same choices, turned around",
                        target: %w[any production show genre contractor], when: %w[ever within before after] },
    "has_ticket" => { group: "tickets", label: "Has a ticket to", hint: "a date that is still coming",
                      target: %w[any production show genre contractor] },
    "no_ticket" => { group: "tickets", label: "Does not have a ticket to", hint: "a date that is still coming",
                     target: %w[any production show genre contractor] },
    "times_at_least" => { group: "tickets", label: "Came at least", hint: "this many times, in a stretch of time",
                          count: { min: 1, default: 3 }, target: %w[any production genre contractor], when: %w[ever within before after] },
    "first_bought" => { group: "tickets", label: "First bought", hint: "before, after, or in the last",
                        when: %w[within before after], when_default: "within" },
    "last_bought" => { group: "tickets", label: "Last bought", hint: "before, after, in the last, or not in the last",
                       when: %w[within not_within before after], when_default: "not_within" },
    "spent_at_least" => { group: "tickets", label: "Spent at least", hint: "on tickets, in a stretch of time",
                          dollars: { min: 1, default: 100 }, when: %w[ever within before after] },
    "bought_tier" => { group: "tickets", label: "Bought a kind of ticket", hint: "such as VIP", tier: true },
    "party_at_least" => { group: "tickets", label: "Bought for a party of", hint: "this many or more", count: { min: 2, default: 4 } },
    "used_code" => { group: "tickets", label: "Used a discount code", hint: "any code, or one of them", code: true },
    "checked_in" => { group: "tickets", label: "Was checked in at the door for", hint: "any show, a production, or a date",
                      target: %w[any production show genre contractor], when: %w[ever within before after] },
    "not_checked_in" => { group: "tickets", label: "Had a ticket and was not checked in for", hint: "a date that has passed",
                          target: %w[any production show genre contractor], when: %w[ever within before after] },
    # Courses
    "registered_course" => { group: "courses", label: "Registered for", hint: "any course, or one of them",
                             target: %w[any production], courses: true, when: %w[ever within before after] },
    # Following
    "followed" => { group: "following", label: "Started following you", hint: "before, after, in the last, or since your last email",
                    when: %w[within before after since_last_email], when_default: "within" },
    "joined_from" => { group: "following", label: "Joined from", hint: "your checkout, your sign-up page, a spreadsheet, by hand",
                       kind: true },
    "on_list" => { group: "following", label: "Is on the list", hint: "one of your lists", list: true },
    "not_on_list" => { group: "following", label: "Is not on the list", hint: "one of your lists", list: true },
    # Emails
    "sent_email" => { group: "emails", label: "Was sent", hint: "an email, or any email", email: true, when: %w[ever within before after] },
    "not_sent_email" => { group: "emails", label: "Was not sent", hint: "an email, or any email", email: true, when: %w[ever within before after] },
    "opened" => { group: "emails", label: "Opened", hint: "an email, or any email", email: true, when: %w[ever within before after] },
    "not_opened" => { group: "emails", label: "Was sent and did not open", hint: "an email, or any email", email: true,
                      when: %w[ever within before after] },
    "clicked" => { group: "emails", label: "Clicked", hint: "any link, or a show's button", email: true, link: true,
                   when: %w[ever within before after] },
    "bought_from_email" => { group: "emails", label: "Bought tickets from", hint: "an email, or any email", email: true },
    "opened_none_of_last" => { group: "emails", label: "Opened none of the last", hint: "this many emails", count: { min: 1, default: 5 } },
    # People
    "in_team" => { group: "people", label: "Is in", hint: "your cast, crew, or staff", who: true },
    "not_in_team" => { group: "people", label: "Is not in", hint: "your cast, crew, or staff", who: true },
    "in_segment" => { group: "people", label: "Is in the segment", hint: "a segment inside a segment", segment: true },
    "not_in_segment" => { group: "people", label: "Is not in the segment", hint: "a segment inside a segment", segment: true }
  }.freeze

  GROUPS = { "tickets" => "Tickets", "courses" => "Courses", "following" => "Following", "emails" => "Emails", "people" => "People" }.freeze

  module_function

  def group?(node) = node.is_a?(Hash) && !node.key?("type") && node.key?("conditions")

  # The rule as the app keeps it: only what TYPES knows, values in their
  # own kind, groups no deeper than allowed. Takes a hash, a JSON string, or
  # nothing.
  def clean(rule)
    rule = parse(rule)
    { "match" => rule["match"] == "any" ? "any" : "all", "conditions" => clean_children(rule["conditions"], 0) }
  end

  def parse(rule)
    rule = JSON.parse(rule) if rule.is_a?(String) && rule.present?
    rule = rule.to_unsafe_h if rule.respond_to?(:to_unsafe_h)
    rule.is_a?(Hash) ? rule.deep_stringify_keys : {}
  rescue JSON::ParserError
    {}
  end

  def clean_children(children, depth)
    children = children.values if children.is_a?(Hash)
    Array(children).filter_map do |child|
      next unless child.is_a?(Hash)

      child = child.stringify_keys
      if group?(child)
        next if depth >= MAX_GROUP_DEPTH

        inner = clean_children(child["conditions"], depth + 1)
        { "match" => child["match"] == "any" ? "any" : "all", "conditions" => inner } if inner.any?
      elsif TYPES.key?(child["type"])
        clean_condition(child)
      end
    end
  end

  def clean_condition(condition)
    spec = TYPES.fetch(condition["type"])
    out = { "type" => condition["type"] }
    out["target"] = clean_target(condition["target"], spec) if spec[:target]
    out["count"] = [ condition["count"].to_i, spec[:count][:min] ].max if spec[:count]
    out["dollars"] = [ condition["dollars"].to_i, spec[:dollars][:min] ].max if spec[:dollars]
    out["tier"] = condition["tier"].to_s.squish.first(120) if spec[:tier]
    out["code"] = id_or_any(condition["code"]) if spec[:code]
    out["kind"] = condition["kind"].to_s.presence_in(JOINED_FROM.keys) || "checkout" if spec[:kind]
    out["list_id"] = condition["list_id"].to_i if spec[:list]
    out["email"] = id_or_any(condition["email"]) if spec[:email]
    out["link"] = clean_link(condition["link"]) if spec[:link]
    out["who"] = condition["who"].to_s.presence_in(TEAMS.keys) || "any" if spec[:who]
    out["segment_id"] = condition["segment_id"].to_i if spec[:segment]
    out.merge!(clean_when(condition, spec)) if spec[:when]
    out
  end

  def id_or_any(value) = value.to_s.match?(/\A\d+\z/) ? value.to_i : "any"

  # A rule saved before groups had no "when" on most rules, and a plain
  # before or after on last_bought; both still read.
  def clean_when(condition, spec)
    mode = condition["when"].to_s.presence_in(spec[:when]) || (spec[:when].include?("ever") ? "ever" : spec[:when_default])
    case mode
    when "within", "not_within"
      { "when" => mode, "amount" => condition["amount"].to_i.clamp(1, 10_000), "unit" => condition["unit"].to_s.presence_in(UNITS) || "days" }
    when "before", "after"
      { "when" => mode, "date" => (Date.iso8601(condition["date"].to_s).to_s rescue nil) }
    else
      { "when" => mode }
    end
  end

  def clean_target(target, spec)
    kind, id = target.to_s.split(":", 2)
    kinds = spec[:target] + %w[list type]
    return "any" unless kind.in?(kinds) && kind != "any"

    case kind
    when "genre" then "genre:#{id.to_s.presence_in(ProductionGenres.keys)}"
    when "type" then "type:#{id.to_s.presence_in(%w[in_house third_party course]) || 'in_house'}"
    else "#{kind}:#{id.to_s[/\A\d+\z/]}"
    end
  end

  def clean_link(link)
    kind, id = link.to_s.split(":", 2)
    kind == "show" ? "show:#{id.to_s[/\A\d+\z/]}" : "any"
  end

  # Every condition in the tree, with where it sits ("0", "1.0", "1.1").
  def each_condition(rule, prefix = nil, &block)
    Array(rule["conditions"]).each_with_index do |child, index|
      path = [ prefix, index ].compact.join(".")
      group?(child) ? each_condition(child, path, &block) : yield(child, path)
    end
  end

  # The paths of conditions whose boxes aren't all filled in, or that name
  # something that isn't this organization's.
  def unfinished(organization, rule)
    lookup = Lookup.new(organization)
    paths = []
    each_condition(rule) { |condition, path| paths << path unless finished?(condition, lookup) }
    paths
  end

  def finished?(condition, lookup)
    spec = TYPES[condition["type"]]
    return false unless spec
    return false if spec[:target] && !lookup.target?(condition["target"])
    return false if condition["when"].in?(%w[before after]) && condition["date"].blank?
    return false if spec[:tier] && condition["tier"].blank?
    return false if spec[:code] && condition["code"] != "any" && !lookup.code?(condition["code"])
    return false if spec[:list] && !lookup.list?(condition["list_id"])
    return false if spec[:email] && condition["email"] != "any" && !lookup.email?(condition["email"])
    return false if spec[:link] && condition["link"] != "any" && !lookup.target?(condition["link"])
    return false if spec[:segment] && !lookup.segment?(condition["segment_id"])

    true
  end

  # The segments a rule names, anywhere in it.
  def segment_ids(rule)
    ids = []
    each_condition(rule) { |condition, _| ids << condition["segment_id"].to_i if condition["type"].in?(%w[in_segment not_in_segment]) }
    ids.uniq
  end

  # Whether a segment saved with this rule would contain itself, straight
  # away or by way of the segments it names.
  def loops?(organization, segment_id, rule)
    return false if segment_id.nil?

    rules = organization.segments.pluck(:id, :rule).to_h
    seen = Set.new
    queue = segment_ids(rule)
    until queue.empty?
      id = queue.shift
      return true if id == segment_id
      next unless seen.add?(id)

      queue.concat(segment_ids(clean(rules[id])))
    end
    false
  end

  # Whether each thing a rule names is this organization's. One instance
  # reads each kind once.
  class Lookup
    def initialize(organization)
      @organization = organization
    end

    def target?(target)
      kind, id = target.to_s.split(":", 2)
      case kind
      when "any" then true
      when "production" then ids(:productions) { @organization.productions.pluck(:id) }.include?(id.to_i)
      when "show" then id.present? && Show.joins(:production).where(productions: { organization_id: @organization.id }, id: id).exists?
      when "genre" then ProductionGenres.keys.include?(id)
      when "contractor" then ids(:contractors) { @organization.contractors.pluck(:id) }.include?(id.to_i)
      when "list" then list?(id)
      when "type" then true
      else false
      end
    end

    def list?(id) = ids(:lists) { @organization.mailing_lists.pluck(:id) }.include?(id.to_i)
    def code?(id) = ids(:codes) { @organization.ticket_discount_codes.pluck(:id) }.include?(id.to_i)
    def email?(id) = ids(:emails) { @organization.follower_emails.newsletters.pluck(:id) }.include?(id.to_i)
    def segment?(id) = ids(:segments) { @organization.segments.pluck(:id) }.include?(id.to_i)

    private

    def ids(key)
      @ids ||= {}
      @ids[key] ||= yield.to_set
    end
  end
end
