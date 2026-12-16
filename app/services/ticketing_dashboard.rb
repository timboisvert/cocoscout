# frozen_string_literal: true

# Everything Ticketing's home page shows (/manage/ticketing), worked out the
# way the Money hub works out its to-dos: nothing cached, because a nudge
# that's still there after you dealt with it costs trust in all the others.
# Show-level numbers come from Ticketing::ListingStats, so the home page and
# each show's page always agree.
class TicketingDashboard
  # Coming up shows each production once, at its next date, with this many
  # dates in all behind its drawer (Ticketing::ComingUp).
  DATES_PER_PRODUCTION = Ticketing::ComingUp::DATES_PER_PRODUCTION
  PRODUCTIONS = 20
  JUST_PLAYED = 5
  # Drafts for shows this close are worth a nudge.
  DRAFT_HORIZON = 14.days
  SOLD_STATUSES = TicketOrder::WAS_PAID

  Summary = Data.define(:tickets, :gross_cents, :net_cents, :refunded_cents)
  Alert = Data.define(:eyebrow, :headline, :body, :actions, :tone)

  attr_reader :period

  def initialize(organization, period: :last_30_days)
    @organization = organization
    @period = FinancialSummaryService::PERIODS.key?(period.to_s.to_sym) ? period.to_s.to_sym : :last_30_days
  end

  def range
    FinancialSummaryService::PERIODS.fetch(@period).call
  end

  # Tickets sold and money in the period: sales by when they were paid,
  # refunds by when they were given.
  def summary
    @summary ||= begin
      orders = paid_orders.where.not(channel: "comp")
      orders = orders.where(paid_at: range) if range
      tickets = Ticket.where(ticket_order_id: orders.select(:id), status: Ticket::SOLD_STATUSES).count
      refunds = TicketRefund.succeeded.where(organization_id: @organization.id)
      refunds = refunds.where(created_at: range) if range
      held = Ticket.where(ticket_order_id: orders.select(:id), status: Ticket::SOLD_STATUSES)
      included_tax = TaxLine.where(taxable_type: "Ticket", taxable_id: held.select(:id), included: true).sum(:tax_cents)
      gross = held.sum("tickets.price_cents - tickets.discount_cents") - included_tax
      moved = TicketExchange.where(from_order_id: orders.select(:id))
      kept = orders.sum("CASE WHEN money_path = 'cocoscout' THEN org_net_cents WHEN money_path = 'cash' THEN total_cents ELSE 0 END") -
             orders.sum(:tax_cents) - refunds.sum(:org_debit_cents) + refunds.sum(:tax_cents) -
             moved.sum(:moved_cents) + moved.sum(:tax_cents)
      Summary.new(tickets: tickets, gross_cents: gross, net_cents: kept, refunded_cents: refunds.sum(:amount_cents))
    end
  end

  # Tickets sold each day of the period (the last 90 days for longer ones).
  def daily_tickets
    from = [ range&.begin, 89.days.ago.beginning_of_day ].compact.max.to_date
    to = [ range&.end&.to_date, Date.current ].compact.min
    return {} if to < from

    orders = paid_orders.where.not(channel: "comp").where(paid_at: from.beginning_of_day..to.end_of_day)
    per_order = Ticket.where(ticket_order_id: orders.select(:id), status: Ticket::SOLD_STATUSES).group(:ticket_order_id).count
    counts = Hash.new(0)
    orders.pluck(:id, :paid_at).each { |id, paid_at| counts[paid_at.in_time_zone.to_date] += per_order.fetch(id, 0) }
    (from..to).to_h { |day| [ day.iso8601, counts[day] ] }
  end

  # Every production with upcoming dates, soonest next date first: its next
  # date and the few after it, the first few productions.
  def coming_up
    @coming_up ||= Ticketing::ComingUp.by_production(@organization).first(PRODUCTIONS)
  end

  def upcoming_production_count
    @upcoming_production_count ||= upcoming.distinct.count("ticket_listings.production_id")
  end

  # Today's shows still on, and last night's until its door closes (a show
  # running past midnight is still tonight's).
  def tonight
    @tonight ||= with_stats(DoorTonight.still_on(listings.where.not(status: %w[canceled draft]).where(shows: { canceled: false }))
                                       .where("shows.date_and_time <= ?", Time.current.end_of_day)
                                       .order("shows.date_and_time"))
  end

  # Shows whose door is open now (DoorTonight.door_open?), soonest first:
  # Ticketing home leads with them (Tim, 2026-10-16).
  def door_open
    @door_open ||= tonight.select { |listing, _| DoorTonight.door_open?(listing) }
  end

  # Started and no longer on (a matinee once its door closes, Tim,
  # 2026-11-14), so it's here the moment it leaves the upcoming list.
  # Every date that has played, newest first, with its numbers: the Past
  # view of the Ticketing page (Tim, 2026-10-19: a played show's total was
  # hard to find once it fell off Just played).
  PAST = 60
  def past
    @past ||= with_stats(listings.where.not(status: %w[canceled draft])
                                 .where("shows.date_and_time < ?", Time.current)
                                 .where.not(id: tonight.map { |listing, _| listing.id })
                                 .order("shows.date_and_time DESC").limit(PAST))
  end

  def just_played
    @just_played ||= with_stats(listings.where.not(status: %w[canceled draft])
                                        .where("shows.date_and_time < ?", Time.current)
                                        .where.not(id: tonight.map { |listing, _| listing.id })
                                        .order("shows.date_and_time DESC").limit(JUST_PLAYED))
  end

  def drafts_soon
    listings.where(status: "draft").where(shows: { canceled: false })
            .where(shows: { date_and_time: Time.current..DRAFT_HORIZON.from_now })
  end

  # What needs the theater, most urgent first, at most three.
  # The productions here whose dates follow another organization's contract:
  # that organization sells their tickets (LinkedTicketSales).
  # Not a course run under a contract: nobody sells tickets for its
  # sessions, and it has its place in Courses (CoursesWithYou).
  def sold_elsewhere_productions
    @sold_elsewhere_productions ||= ContractConnection.connected.where(linked_organization_id: @organization.id)
                                                      .where.not(contract_id: CourseOffering.where.not(contract_id: nil).select(:contract_id))
                                                      .includes(:linked_production).filter_map(&:linked_production).uniq
  end

  def alerts
    routes = Rails.application.routes.url_helpers
    list = []
    profile = TicketingProfile.for(@organization)
    # An organization whose dates another organization sells (LinkedDates)
    # isn't pushed to open a box office of its own: Ticketing's home says
    # so in a plain card there, under those dates.
    unless profile.enabled? || sold_elsewhere_productions.any?
      list << Alert.new(eyebrow: "Not open yet", headline: "Your box office isn't open yet",
                        body: "Set your shows up and preview their pages as you like; buyers see nothing until you open it.",
                        actions: [ { text: "Open your box office", path: routes.manage_ticketing_settings_section_path(section: "box_office") } ], tone: :pink)
    end
    canceled_with_holders = listings.where(shows: { canceled: true }).where.not(status: "canceled")
                                    .where("shows.date_and_time > ?", Time.current)
                                    .where(id: TicketOrder.paid_like.select(:ticket_listing_id))
    canceled_with_holders.each do |listing|
      list << Alert.new(eyebrow: "Show canceled", headline: "#{listing.display_title} is canceled but people hold tickets",
                        body: "Cancel its ticket sales to refund them and let them know.",
                        actions: [ { text: "Refund buyers", path: routes.manage_cancel_show_form_path(listing.production, listing.show) } ], tone: :amber)
    end
    changed = listings.where(id: TicketShowChange.changed_orders.select(:ticket_listing_id)).where.not(status: %w[draft canceled])
                      .where(shows: { canceled: false }).where("shows.date_and_time > ?", Time.current).order("shows.date_and_time")
    changed.each do |listing|
      list << Alert.new(eyebrow: "The show changed", headline: "#{listing.display_title} moved after people bought tickets",
                        body: "It's now #{listing.show.date_and_time.strftime('%A, %B %-d at %-l:%M %p')}. Let its buyers know.",
                        actions: [ { text: "Tell buyers", path: routes.manage_ticket_listing_change_path(listing) } ], tone: :amber)
    end
    failed_refunds = TicketRefund.where(organization_id: @organization.id, status: "failed").where(created_at: 30.days.ago..)
    if failed_refunds.exists?
      list << Alert.new(eyebrow: "Refunds", headline: "#{failed_refunds.count} #{failed_refunds.count == 1 ? 'refund' : 'refunds'} didn't go through",
                        body: "The buyer hasn't been refunded. Open the order to try again.",
                        actions: [ { text: "See orders", path: routes.manage_ticket_orders_path(status: "paid") } ], tone: :amber)
    end
    # Only the disputes still waiting for a response (ChargeDispute): one
    # that was answered is with the bank, and one that was lost is over, so
    # neither is asked about again (Tim, 2026-12-14).
    waiting = ChargeDispute.waiting_sources(@organization)
    if waiting.any?
      list << Alert.new(eyebrow: "Disputes", headline: "#{waiting.size} disputed #{waiting.one? ? 'charge' : 'charges'} #{waiting.one? ? 'needs' : 'need'} a response",
                        body: "A buyer requested the money back from their bank. Respond in Stripe; check-in times on the order are good evidence.",
                        actions: [ disputed_order_action(waiting, routes) ], tone: :amber)
    end
    # A bank's inquiry has taken nothing, so it's said apart from them.
    inquiries = ChargeDispute.waiting_sources(@organization, inquiries: true)
    if inquiries.any?
      list << Alert.new(eyebrow: "Bank inquiries", headline: "#{inquiries.size} bank #{inquiries.one? ? 'inquiry needs' : 'inquiries need'} a response",
                        body: "No money has left your balance, but an inquiry can become a dispute. Respond in Stripe; check-in times on the order are good evidence.",
                        actions: [ disputed_order_action(inquiries, routes) ], tone: :amber)
    end
    count = drafts_soon.count
    if count.positive?
      list << Alert.new(eyebrow: "Not on sale yet", headline: "#{count} #{count == 1 ? 'show' : 'shows'} in the next two weeks #{count == 1 ? "isn't" : "aren't"} on sale",
                        body: "They're drafts: nobody can buy tickets until you put them on sale.",
                        actions: [ count == 1 ? { text: "Open it", path: routes.manage_ticket_listing_path(drafts_soon.first) } : { text: "See shows", path: routes.manage_ticket_listings_path } ], tone: :amber)
    end
    if BalanceWithdrawal.where(organization_id: @organization.id, status: "failed").where(created_at: 14.days.ago..).exists?
      list << Alert.new(eyebrow: "Withdrawal", headline: "A withdrawal to your bank didn't go through",
                        body: "The money is still in your CocoScout balance.",
                        actions: [ { text: "Your balance", path: routes.manage_ticket_balance_path } ], tone: :amber)
    end
    list.first(3)
  end

  private

  # The one order to respond about, or the orders list.
  def disputed_order_action(sources, routes)
    type, id = sources.first if sources.one?
    return { text: "See orders", path: routes.manage_ticket_orders_path } unless type == "TicketOrder"

    { text: "Open the order", path: routes.manage_ticket_order_path(id) }
  end

  def listings
    @organization.ticket_listings.joins(:show).includes(:production, show: %i[location location_space])
  end

  def upcoming
    Ticketing::ComingUp.new(@organization).upcoming
  end

  def paid_orders
    @organization.ticket_orders.where(status: SOLD_STATUSES)
  end

  def with_stats(scope)
    rows = scope.to_a
    stats = Ticketing::ListingStats.for(rows)
    rows.map { |listing| [ listing, stats.fetch(listing.id) ] }
  end
end
