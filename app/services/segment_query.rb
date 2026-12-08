# frozen_string_literal: true

# Evaluates a segment's rule (SegmentRules) against an organization's
# followers. The whole tree becomes one query: every condition is a test on
# the follower's row or a subquery of follower ids, "all" ands them, "any"
# ors them, and a segment named inside another is written out in place.
# Nothing here loops over followers.
#
# Everything is read through the organization: its followers, its
# productions and dates, its orders, its emails. A rule that names another
# organization's production, date, or segment picks nobody for it.
#
# A buyer is a follower through what the follower bought (FollowerSource,
# written at checkout by FollowTicketBuyerJob), which carries the order.
class SegmentQuery
  LIVE_TICKETS = Ticket::SOLD_STATUSES
  ARRIVED = %w[sent delivered].freeze

  # inside: the segment this rule is saved on, so a rule that names its own
  # segment picks nobody for it instead of going round forever.
  def initialize(organization, rule, now: Time.current, inside: nil)
    @organization = organization
    @rule = SegmentRules.clean(rule)
    @now = now
    @inside = [ inside ].compact
  end

  attr_reader :rule

  # Only people on one of the organization's lists: a buyer who ticked no
  # box is recorded for what they bought, but never emailed. Subscribed or
  # not; a send narrows it to who can be emailed.
  def followers
    test = group_test(@rule, @inside)
    test ? following.where(test) : following
  end

  # Everyone following: on one of the organization's lists that is in use.
  def following
    @organization.followers.where(id: MailingListMembership.where(mailing_list_id: @organization.mailing_lists.active.select(:id)).select(:follower_id))
  end

  # The followers one part of the rule picks by itself: a condition or a
  # group, by where it sits ("0", "1.0").
  def followers_at(path)
    node = path.to_s.split(".").reduce(@rule) { |at, index| at && Array(at["conditions"])[index.to_i] }
    test = node && node_test(node, @inside)
    test ? following.where(test) : following.none
  end

  # The followers left after the first `count` top-level parts: with "all",
  # those who pass every one so far; with "any", those who pass at least one.
  def followers_after(count)
    tests = Array(@rule["conditions"]).first(count).filter_map { |node| node_test(node, @inside) }
    return following if tests.empty?

    following.where(combine(tests, @rule["match"]))
  end

  private

  def table = Follower.arel_table

  def group_test(group, inside)
    tests = Array(group["conditions"]).filter_map { |node| node_test(node, inside) }
    tests.empty? ? nil : combine(tests, group["match"])
  end

  def combine(tests, match)
    joined = tests.drop(1).reduce(tests.first) { |all, test| match == "any" ? all.or(test) : all.and(test) }
    Arel::Nodes::Grouping.new(joined)
  end

  def node_test(node, inside)
    SegmentRules.group?(node) ? group_test(node, inside) : condition_test(node, inside)
  end

  def among(relation) = table[:id].in(Arel.sql(relation.to_sql))
  def not_among(relation) = table[:id].not_in(Arel.sql(relation.to_sql))
  def nobody = Arel::Nodes::Grouping.new(Arel.sql("1 = 0"))
  def anybody = Arel::Nodes::Grouping.new(Arel.sql("1 = 1"))

  def condition_test(condition, inside)
    case condition["type"]
    when "bought" then among(timed(tickets_to(condition["target"]), condition, "follower_sources.occurred_at").select(:follower_id))
    when "never_bought" then not_among(timed(tickets_to(condition["target"]), condition, "follower_sources.occurred_at").select(:follower_id))
    when "has_ticket" then holds_ticket(condition["target"])
    when "no_ticket" then holds_ticket(condition["target"]).not
    when "times_at_least" then among(times(condition))
    when "first_bought" then among(tickets.group(:follower_id).having(edge("MIN(follower_sources.occurred_at)", condition)).select(:follower_id))
    when "last_bought" then among(tickets.group(:follower_id).having(edge("MAX(follower_sources.occurred_at)", condition)).select(:follower_id))
    when "spent_at_least" then among(spent(condition))
    when "bought_tier" then among(bought_tier(condition["tier"]))
    when "party_at_least" then among(party(condition["count"]))
    when "used_code" then among(used_code(condition["code"]))
    when "checked_in" then among(checked_in(condition))
    when "not_checked_in" then among(not_checked_in(condition))
    when "registered_course" then among(timed(courses_of(condition["target"]), condition, "follower_sources.occurred_at").select(:follower_id))
    when "followed" then followed(condition)
    when "joined_from" then among(sources.where(kind: condition["kind"].to_s).select(:follower_id))
    when "on_list" then among(on_list(condition["list_id"]))
    when "not_on_list" then not_among(on_list(condition["list_id"]))
    when "sent_email" then among(timed(copies(condition["email"]).went, condition, "follower_email_deliveries.sent_at").select(:follower_id))
    when "not_sent_email" then not_among(timed(copies(condition["email"]).went, condition, "follower_email_deliveries.sent_at").select(:follower_id))
    when "opened" then among(timed(copies(condition["email"]).opened, condition, "follower_email_deliveries.opened_at").select(:follower_id))
    when "not_opened"
      among(timed(copies(condition["email"]).went, condition, "follower_email_deliveries.sent_at")
              .group(:follower_id).having("COUNT(follower_email_deliveries.opened_at) = 0").select(:follower_id))
    when "clicked" then among(clicked(condition))
    when "bought_from_email" then bought_from(condition["email"])
    when "opened_none_of_last" then among_sql(opened_none_of_last(condition["count"]))
    when "in_team" then in_team(condition["who"])
    when "not_in_team" then in_team(condition["who"]).not
    when "in_segment" then in_segment(condition["segment_id"], inside)
    when "not_in_segment" then in_segment(condition["segment_id"], inside).not
    end
  end

  def among_sql(sql) = table[:id].in(Arel.sql(sql))

  # ---- what they bought ----

  def sources
    FollowerSource.joins(:follower).where(followers: { organization_id: @organization.id })
  end

  def tickets = sources.where(kind: "checkout")

  def productions_for(target)
    kind, id = target.to_s.split(":", 2)
    case kind
    when "production" then @organization.productions.where(id: id)
    when "genre" then @organization.productions.where(genre: id)
    when "contractor"
      @organization.productions.where(id: Contract.where(organization_id: @organization.id, contractor_id: @organization.contractors.where(id: id).select(:id))
                                                  .where.not(production_id: nil).select(:production_id))
    when "list" then @organization.productions.where(id: MailingListProduction.where(mailing_list_id: @organization.mailing_lists.where(id: id).select(:id)).select(:production_id))
    when "type" then @organization.productions.where(production_type: id.presence_in(%w[in_house third_party course]) || "in_house")
    end
  end

  def own_shows = Show.joins(:production).where(productions: { organization_id: @organization.id })

  # Purchases narrowed to a target, on any relation that carries
  # follower_sources.
  def to_target(relation, target)
    kind, id = target.to_s.split(":", 2)
    case kind
    when "any", nil, "" then relation
    when "show" then relation.where(follower_sources: { show_id: own_shows.where(id: id).select(:id) })
    else
      productions = productions_for(target)
      productions ? relation.where(follower_sources: { production_id: productions.select(:id) }) : relation.none
    end
  end

  def tickets_to(target) = to_target(tickets, target)

  def courses_of(target) = to_target(sources.where(kind: "course"), target)

  # A stretch of time on a column ("table.column"): the last so many days,
  # or before or after a date. "ever" leaves the relation alone.
  def timed(relation, condition, column)
    table, name = column.split(".")
    at = Arel::Table.new(table)[name]
    case condition["when"]
    when "within" then relation.where(at.gteq(ago(condition)))
    when "not_within" then relation.where(at.lt(ago(condition)))
    when "before" then (date = day(condition)) ? relation.where(at.lt(date.beginning_of_day)) : relation.none
    when "after" then (date = day(condition)) ? relation.where(at.gteq(date.beginning_of_day)) : relation.none
    else relation
    end
  end

  # The same stretch as a test on a first or last purchase.
  def edge(aggregate, condition)
    case condition["when"]
    when "within" then [ "#{aggregate} >= ?", ago(condition) ]
    when "not_within" then [ "#{aggregate} < ?", ago(condition) ]
    when "after" then (date = day(condition)) ? [ "#{aggregate} >= ?", date.beginning_of_day ] : "1 = 0"
    else (date = day(condition)) ? [ "#{aggregate} < ?", date.beginning_of_day ] : "1 = 0"
    end
  end

  def ago(condition)
    amount = [ condition["amount"].to_i, 1 ].max
    unit = condition["unit"].to_s.presence_in(SegmentRules::UNITS) || "days"
    @now - amount.public_send(unit)
  end

  def day(condition) = (Date.iso8601(condition["date"].to_s) rescue nil)

  # How many dates they bought tickets to. A purchase with no date on it
  # (kept from before dates were recorded) counts by its order.
  def times(condition)
    count = [ condition["count"].to_i, 1 ].max
    timed(tickets_to(condition["target"]), condition, "follower_sources.occurred_at")
      .group(:follower_id)
      .having("COUNT(DISTINCT COALESCE(follower_sources.show_id, -follower_sources.ticket_order_id)) >= ?", count)
      .select(:follower_id)
  end

  def spent(condition)
    cents = [ condition["dollars"].to_i, 1 ].max * 100
    timed(tickets.joins(:ticket_order), condition, "follower_sources.occurred_at")
      .where(ticket_orders: { organization_id: @organization.id })
      .group(:follower_id).having("SUM(ticket_orders.total_cents - ticket_orders.refunded_cents) >= ?", cents).select(:follower_id)
  end

  def with_live_tickets(relation)
    relation.joins("INNER JOIN tickets ON tickets.ticket_order_id = follower_sources.ticket_order_id").where(tickets: { status: LIVE_TICKETS })
  end

  def bought_tier(name)
    with_live_tickets(tickets).joins("INNER JOIN ticket_tiers ON ticket_tiers.id = tickets.ticket_tier_id")
                              .where("LOWER(ticket_tiers.name) = ?", name.to_s.downcase).select(:follower_id)
  end

  def party(count)
    with_live_tickets(tickets).group("follower_sources.follower_id", "follower_sources.ticket_order_id")
                              .having("COUNT(*) >= ?", [ count.to_i, 1 ].max).select("follower_sources.follower_id")
  end

  def used_code(code)
    orders = tickets.joins(:ticket_order).where(ticket_orders: { organization_id: @organization.id })
    orders = if code == "any"
      orders.where.not(ticket_orders: { ticket_discount_code_id: nil })
    else
      orders.where(ticket_orders: { ticket_discount_code_id: @organization.ticket_discount_codes.where(id: code).select(:id) })
    end
    orders.select(:follower_id)
  end

  def checked_in(condition)
    timed(with_live_tickets(tickets_to(condition["target"])).where.not(tickets: { checked_in_at: nil }), condition, "tickets.checked_in_at")
      .select(:follower_id)
  end

  # A ticket to a date that has passed, with nobody on the order checked in.
  def not_checked_in(condition)
    held = with_live_tickets(tickets_to(condition["target"]))
           .joins("INNER JOIN shows ON shows.id = follower_sources.show_id").where("shows.date_and_time < ?", @now)
    timed(held, condition, "shows.date_and_time")
      .group("follower_sources.follower_id", "follower_sources.ticket_order_id")
      .having("COUNT(tickets.checked_in_at) = 0").select("follower_sources.follower_id")
  end

  # Holds a live ticket to a date that is still coming. The order is one of
  # the follower's recorded purchases, or carries the follower's address (a
  # ticket moved to another date keeps the buyer, not the record).
  def holds_ticket(target)
    coming = own_shows.where(canceled: false).where("shows.date_and_time >= ?", @now)
    kind, id = target.to_s.split(":", 2)
    coming = case kind
    when "any", nil, "" then coming
    when "show" then coming.where(id: id)
    else (productions = productions_for(target)) ? coming.where(production_id: productions.select(:id)) : coming.none
    end
    orders = TicketOrder.where(organization_id: @organization.id, ticket_listing_id: TicketListing.where(show_id: coming.select(:id)).select(:id))
                        .where(id: Ticket.where(status: LIVE_TICKETS).select(:ticket_order_id))
    by_record = among(sources.where(ticket_order_id: orders.select(:id)).select(:follower_id))
    by_address = table[:email].in(Arel.sql(orders.where.not(buyer_email: [ nil, "" ]).select("LOWER(TRIM(ticket_orders.buyer_email))").to_sql))
    Arel::Nodes::Grouping.new(by_record.or(by_address))
  end

  # ---- following ----

  def followed(condition)
    created = table[:created_at]
    case condition["when"]
    when "since_last_email"
      last = @organization.follower_emails.newsletters.where.not(sent_at: nil).maximum(:sent_at)
      last ? created.gt(last) : anybody
    when "before" then (date = day(condition)) ? created.lt(date.beginning_of_day) : nobody
    when "after" then (date = day(condition)) ? created.gteq(date.beginning_of_day) : nobody
    else created.gteq(ago(condition))
    end
  end

  def on_list(list_id)
    MailingListMembership.where(mailing_list_id: @organization.mailing_lists.where(id: list_id).select(:id)).select(:follower_id)
  end

  # ---- emails ----

  def newsletters = @organization.follower_emails.newsletters

  def copies(email)
    emails = email == "any" ? newsletters : newsletters.where(id: email)
    FollowerEmailDelivery.where(follower_email_id: emails.select(:id)).where.not(follower_id: nil)
  end

  def clicked(condition)
    rows = timed(copies(condition["email"]).clicked, condition, "follower_email_deliveries.clicked_at")
    kind, id = condition["link"].to_s.split(":", 2)
    return rows.select(:follower_id) unless kind == "show"

    patterns = show_link_patterns(id)
    return rows.none.select(:follower_id) if patterns.empty?

    links = FollowerEmailLink.where(follower_email_id: newsletters.select(:id))
                             .where(patterns.map { "follower_email_links.url LIKE ?" }.join(" OR "), *patterns)
    rows.where(id: FollowerEmailClick.where(follower_email_link_id: links.select(:id)).select(:follower_email_delivery_id)).select(:follower_id)
  end

  # What a date's button links to in an email (FollowerMailer#show_block),
  # as LIKE patterns: its ticket page here, or the other site's address.
  def show_link_patterns(show_id)
    show = own_shows.find_by(id: show_id)
    sold = show && FollowerEmailTickets.for(show, @organization)
    return [] unless sold

    if sold.cocoscout?
      path = Rails.application.routes.url_helpers.tickets_event_path(org: sold.profile.slug, event: sold.listing.slug)
      escaped = ActiveRecord::Base.sanitize_sql_like(path)
      [ "%#{escaped}", "%#{escaped}?%" ]
    else
      [ "#{ActiveRecord::Base.sanitize_sql_like(sold.url.to_s)}%" ]
    end
  end

  # A paid order made from one of the email's links, by a buyer with the
  # follower's address: what an email's report calls "Bought".
  def bought_from(email)
    keys = (email == "any" ? newsletters : newsletters.where(id: email)).where.not(sent_at: nil).pluck(:id).map { |id| "fe-#{id}" }
    return nobody if keys.empty?

    orders = FollowerEmailSales.orders_for(@organization).where("ticket_orders.utm ->> 'campaign' IN (?)", keys)
    table[:email].in(Arel.sql(orders.where.not(buyer_email: [ nil, "" ]).select("LOWER(TRIM(ticket_orders.buyer_email))").to_sql))
  end

  # Their latest emails that arrived, counted back from the newest: at
  # least this many, and none of them opened.
  def opened_none_of_last(count)
    count = [ count.to_i, 1 ].max
    recent = copies("any").where(status: ARRIVED)
                          .select("follower_email_deliveries.follower_id, follower_email_deliveries.opened_at, " \
                                  "ROW_NUMBER() OVER (PARTITION BY follower_email_deliveries.follower_id " \
                                  "ORDER BY follower_email_deliveries.sent_at DESC NULLS LAST, follower_email_deliveries.id DESC) AS place")
    "SELECT recent.follower_id FROM (#{recent.to_sql}) recent WHERE recent.place <= #{count} " \
      "GROUP BY recent.follower_id HAVING COUNT(*) = #{count} AND COUNT(recent.opened_at) = 0"
  end

  # ---- people ----

  # The follower is one of the organization's own people: linked to the
  # person, or carrying the person's address.
  def in_team(who)
    people = SegmentTeam.new(@organization).people(who)
    # NOT NULL first: "not in your staff" turns this around, and a follower
    # with no person must come out false, never unknown.
    by_person = table[:person_id].not_eq(nil).and(table[:person_id].in(Arel.sql(people.select(:id).to_sql)))
    by_address = table[:email].in(Arel.sql(people.where.not(email: [ nil, "" ]).select("LOWER(people.email)").to_sql))
    Arel::Nodes::Grouping.new(by_person.or(by_address))
  end

  # Another segment, written out in place. One that would contain itself
  # picks nobody.
  def in_segment(segment_id, inside)
    return nobody if inside.include?(segment_id.to_i)

    segment = @organization.segments.find_by(id: segment_id)
    return nobody unless segment

    group_test(SegmentRules.clean(segment.rule), inside + [ segment.id ]) || anybody
  end
end
