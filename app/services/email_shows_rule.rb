# frozen_string_literal: true

# A rule in place of fixed shows (the Newsletters redesign, page 24). In a
# template, a "several shows" block may hold one, under "rule" in the
# block's own hash: everything coming up, one kind of show, one
# contractor's shows, or shows picked each time. It is turned into real
# dates on the day an email is started from the template
# (NewsletterTemplateFill), so the lineup is current each time.
#
#   "rule" => { "which" => "upcoming", "days" => 30, "kind" => nil,
#               "contractor_id" => nil, "skip_sold_out" => true,
#               "skip_not_on_sale" => true, "limit" => 12 }
#   "layout" => "three"
#
# A rule lists dates. It never counts how many dates a show runs.
module EmailShowsRule
  # which => what the builder calls it
  WHICH = {
    "upcoming" => "Everything coming up",
    "kind" => "One kind of show",
    "contractor" => "One contractor's shows",
    "pick" => "Shows I pick each time"
  }.freeze
  DAYS = [ 7, 14, 30, 60, 90 ].freeze
  LIMITS = [ 3, 4, 6, 8, 9, 12, 20 ].freeze
  LAYOUTS = { "list" => "A list", "two" => "Two across", "three" => "Three across" }.freeze
  DEFAULT = { "which" => "upcoming", "days" => 30, "skip_sold_out" => false, "skip_not_on_sale" => false, "limit" => 12 }.freeze
  # How many dates are read before the ones sold out or not on sale are
  # left out.
  READ_AHEAD = 80

  module_function

  # A rule as it is kept: only what this organization can name, each part
  # one of the choices offered. `fields` is what a builder posts, or a rule
  # already kept.
  def clean(organization, fields)
    fields = fields.respond_to?(:to_unsafe_h) ? fields.to_unsafe_h : fields.to_h
    fields = fields.stringify_keys
    which = fields["which"].to_s.presence_in(WHICH.keys) || "upcoming"
    rule = {
      "which" => which,
      "days" => fields["days"].to_i.presence_in(DAYS) || 30,
      "skip_sold_out" => truthy?(fields["skip_sold_out"]),
      "skip_not_on_sale" => truthy?(fields["skip_not_on_sale"]),
      "limit" => fields["limit"].to_i.presence_in(LIMITS) || 12
    }
    rule["kind"] = fields["kind"].to_s.presence_in(ProductionGenres.keys) if which == "kind"
    rule["contractor_id"] = organization.contractors.where(id: fields["contractor_id"].to_i).pick(:id) if which == "contractor"
    rule
  end

  def layout(value) = value.to_s.presence_in(LAYOUTS.keys) || "list"

  # Whether the rule finds its own dates. "Shows I pick each time" leaves
  # an empty lineup to fill by hand.
  def fills_itself?(rule)
    rule.is_a?(Hash) && rule["which"].to_s != "pick" && WHICH.key?(rule["which"].to_s)
  end

  # The dates the rule finds on that day, soonest first: this
  # organization's own, not canceled, inside the rule's days.
  def show_ids(organization, rule, at: Time.current)
    return [] unless organization && fills_itself?(rule)

    rule = clean(organization, rule)
    shows = Show.joins(:production).where(productions: { organization_id: organization.id }, canceled: false)
                .where(date_and_time: at..(at + rule["days"].days))
    case rule["which"]
    when "kind"
      return [] if rule["kind"].blank?

      shows = shows.where(productions: { genre: rule["kind"] })
    when "contractor"
      return [] if rule["contractor_id"].blank?

      shows = shows.where(production_id: Contract.where(organization_id: organization.id, contractor_id: rule["contractor_id"])
                                                 .where.not(status: "cancelled").select(:production_id))
    end
    found = shows.includes(:production, :ticket_listing).order(:date_and_time, :id).limit(READ_AHEAD).to_a
    if rule["skip_sold_out"] || rule["skip_not_on_sale"]
      # "Not on sale yet" means something only where tickets are sold: an
      # organization with no ticket page keeps every date.
      sells = NewsletterStarters.ticket_page_url(organization).present?
      found = found.reject { |show| left_out?(show, organization, rule, at, sells: sells) }
    end
    found.first(rule["limit"]).map(&:id)
  end

  # The rule in plain words, for a template's own page: "Everything coming
  # up in the next 30 days, leaving out dates that are sold out."
  def words(organization, rule)
    rule = clean(organization, rule)
    return "Shows you pick each time you start an email." if rule["which"] == "pick"

    days = "in the next #{rule['days']} days"
    what = case rule["which"]
    when "kind"
      kind = rule["kind"] == "other" ? "Other kinds of show" : (ProductionGenres.label(rule["kind"]) || "One kind of show")
      "#{kind} coming up #{days}"
    when "contractor"
      name = organization.contractors.where(id: rule["contractor_id"]).pick(:name)
      "#{name ? "#{name}'s" : "One contractor's"} shows coming up #{days}"
    else "Everything coming up #{days}"
    end
    left_out = [ ("dates that are sold out" if rule["skip_sold_out"]), ("dates not on sale yet" if rule["skip_not_on_sale"]) ].compact
    left_out.any? ? "#{what}, leaving out #{left_out.to_sentence(two_words_connector: ' and ')}." : "#{what}."
  end

  # Sold out, or with nowhere to buy a ticket right now. A date sold on
  # another site is kept: nothing here knows its seats.
  def left_out?(show, organization, rule, at, sells: true)
    sold = FollowerEmailTickets.for(show, organization)
    return rule["skip_not_on_sale"] && sells if sold.nil?
    return false unless sold.cocoscout?
    return rule["skip_not_on_sale"] unless sold.listing.selling?(at)

    rule["skip_sold_out"] && sold.listing.inventory.sold_out?
  end

  def truthy?(value) = [ true, "1", "true", "on", 1 ].include?(value)
end
