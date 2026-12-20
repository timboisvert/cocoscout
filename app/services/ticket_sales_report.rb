# frozen_string_literal: true

# A theater's ticket sales for a month or a quarter (Ticketing → Reports):
# the totals, then the same money by show, by ticket type, by channel and
# by day, plus a buyer list. Counted by the day each order was paid, or by
# the day of its show (basis "sale" / "event"), like the taxes report.
#
# The numbers mean what they mean everywhere else in Ticketing:
#   tickets     — paid tickets held at the end (refunded ones drop out);
#                 comps are counted apart
#   gross_cents — face value after discounts, without tax or fees (what
#                 Show Financials records)
#   net_cents   — what the theater keeps after our fee, card processing,
#                 refunds and the tax it collected
#   outside     — tickets sold on other sites, as typed on the show's page
#                 (TicketOutsideSale), with their money when it was typed.
#                 Other sites give no sale day, so these always count by the
#                 day of the show, whatever the basis. By show only, as
#                 Attendance counts them; never in what the theater keeps.
class TicketSalesReport
  BASES = %w[sale event].freeze
  GRAINS = %w[day week month].freeze

  Summary = Data.define(:tickets, :comps, :orders, :gross_cents, :product_cents, :tax_cents, :platform_fee_cents,
                        :processing_cents, :buyer_fee_cents, :refunded_cents, :net_cents, :outside, :outside_cents)
  ShowRow = Data.define(:listing, :tickets, :outside, :comps, :gross_cents, :outside_cents, :product_cents, :refunded_cents, :net_cents, :money_state)
  # paid_cents: what the buyers paid for the tickets, any tax inside the
  # price included: a Pay what you can average is of what was chosen.
  TypeRow = Data.define(:name, :tickets, :gross_cents, :pay_what_you_can, :paid_cents) do
    def average_cents = tickets.positive? ? ((pay_what_you_can ? paid_cents : gross_cents).to_f / tickets).round : 0
  end
  # Pay what you can tickets by what their buyers chose (Pay what you can,
  # Tim 2026-12-19): each amount offered, another amount, and $0.00, with
  # the least, the most, and the middle paid, and how many orders covered
  # the fees. chose: [[cents or :another, tickets]].
  Choices = Data.define(:tickets, :gross_cents, :paid_cents, :chose, :least_cents, :most_cents, :median_cents, :covered_orders, :minimums) do
    def average_cents = tickets.positive? ? (paid_cents.to_f / tickets).round : 0
  end
  ChannelRow = Data.define(:channel, :label, :orders, :tickets, :gross_cents)
  DateRow = Data.define(:from, :to, :orders, :tickets, :comps, :gross_cents, :product_cents, :tax_cents, :fee_cents, :refunded_cents, :net_cents)
  BuyerRow = Data.define(:name, :email, :phone, :show, :show_at, :code, :bought_at, :tickets, :products, :total_cents, :channel, :status)

  attr_reader :from, :to, :basis

  # production_ids: only these productions' shows (a production-team
  # member's reports); nil means the whole organization.
  def initialize(organization, from:, to:, basis: "sale", production_ids: nil)
    @organization = organization
    @from = from
    @to = to
    @basis = BASES.include?(basis) ? basis : "sale"
    @production_ids = production_ids
  end

  def summary
    @summary ||= Summary.new(
      tickets: paid_tickets.size, comps: comp_tickets.size, orders: orders.count { |o| o.channel != "comp" },
      gross_cents: paid_tickets.sum { |t| face(t) }, product_cents: items.sum { |i| product_face(i) }, tax_cents: tax_cents(orders),
      platform_fee_cents: orders.sum(&:platform_fee_cents) - refunds.sum(&:platform_fee_waived_cents),
      processing_cents: orders.sum(&:processing_cents), buyer_fee_cents: orders.sum(&:buyer_fee_cents),
      refunded_cents: refunds.sum(&:amount_cents), net_cents: net_cents(orders, refunds),
      outside: outside_sales.values.sum { |o| o[:tickets] }, outside_cents: outside_sales.values.sum { |o| o[:cents] }
    )
  end

  # Each show with sales in the period, here or on other sites, soonest first.
  def by_show
    @by_show ||= begin
      by_listing = orders.group_by(&:ticket_listing)
      (by_listing.keys | outside_listings).map do |listing|
        rows = by_listing.fetch(listing, [])
        ids = rows.map(&:id).to_set
        tickets = paid_tickets.select { |t| ids.include?(t.ticket_order_id) }
        show_refunds = refunds.select { |r| ids.include?(r.ticket_order_id) }
        outside = outside_sales.fetch(listing.id, { tickets: 0, cents: 0 })
        ShowRow.new(listing: listing, tickets: tickets.size, outside: outside[:tickets], comps: comp_tickets.count { |t| ids.include?(t.ticket_order_id) },
                    gross_cents: tickets.sum { |t| face(t) }, outside_cents: outside[:cents],
                    product_cents: items.select { |i| ids.include?(i.ticket_order_id) }.sum { |i| product_face(i) },
                    refunded_cents: show_refunds.sum(&:amount_cents), net_cents: net_cents(rows, show_refunds),
                    money_state: money_state(listing))
      end.sort_by { |row| row.listing.show.date_and_time }
    end
  end

  # Ticket types by name across the period's shows.
  def by_type
    @by_type ||= paid_tickets.group_by { |t| [ t.ticket_tier.name, t.ticket_tier.pay_what_you_can? ] }.map do |(name, pwyc), tickets|
      TypeRow.new(name: name, tickets: tickets.size, gross_cents: tickets.sum { |t| face(t) }, pay_what_you_can: pwyc,
                  paid_cents: tickets.sum { |t| t.price_cents - t.discount_cents.to_i })
    end.sort_by { |row| [ -row.gross_cents, row.name ] }
  end

  # What Pay what you can buyers chose in the period; nil when none sold.
  def pwyc_choices
    return @pwyc_choices if defined?(@pwyc_choices)

    tickets = paid_tickets.select { |t| t.ticket_tier.pay_what_you_can? }
    return @pwyc_choices = nil if tickets.empty?

    listings = TicketListing.where(id: tickets.map { |t| t.ticket_tier.ticket_listing_id }.uniq).index_by(&:id)
    options = listings.transform_values { |listing| PricingOptions.for(listing) }
    chosen = TicketOrder.where(id: tickets.map(&:ticket_order_id).uniq).pluck(:id, :pwyc_amount_cents, :pwyc_cover_fees)
    amount_by_order = chosen.to_h { |id, cents, _| [ id, cents ] }
    offered = options.values.flat_map(&:offered).uniq.sort
    counts = Hash.new(0)
    tickets.each do |ticket|
      cents = amount_by_order[ticket.ticket_order_id] || ticket.price_cents
      offered_here = options[ticket.ticket_tier.ticket_listing_id]&.offered || []
      # $0.00 is counted by itself, never as another amount.
      counts[offered_here.include?(cents) ? cents : (cents.to_i.zero? ? 0 : :another)] += 1
    end
    # What each buyer chose, tax inside it included, so the least can
    # never read under the minimum.
    faces = tickets.map { |t| amount_by_order[t.ticket_order_id] || (t.price_cents - t.discount_cents.to_i) }.sort
    middle = faces.size / 2
    @pwyc_choices = Choices.new(
      tickets: tickets.size, gross_cents: tickets.sum { |t| face(t) }, paid_cents: faces.sum,
      chose: (offered | (counts[0].positive? ? [ 0 ] : [])).sort.map { |cents| [ cents, counts[cents] ] } + [ [ :another, counts[:another] ] ],
      least_cents: faces.first, most_cents: faces.last,
      median_cents: faces.size.odd? ? faces[middle] : ((faces[middle - 1] + faces[middle]) / 2.0).round,
      covered_orders: chosen.count { |_, _, covered| covered },
      minimums: options.values.map(&:minimum_cents).uniq.sort
    )
  end

  # Where the orders came from.
  def by_channel
    @by_channel ||= orders.group_by(&:channel).map do |channel, rows|
      ids = rows.map(&:id).to_set
      tickets = held_tickets.select { |t| ids.include?(t.ticket_order_id) }
      ChannelRow.new(channel: channel, label: Ticketing::ListingStats::CHANNELS.fetch(channel, channel), orders: rows.size,
                     tickets: tickets.size, gross_cents: tickets.sum { |t| face(t) })
    end.sort_by { |row| -row.tickets }
  end

  # The period a day, a week, or a month at a time, with the money: every
  # day, week, or month of the period in order, the empty ones too (the chart
  # draws them as zero). A sale lands on the day it sold or the day of its
  # show, by the basis. A week starts on Sunday, as everywhere here, and a
  # week or month that crosses the period's ends is cut to the period.
  #   gross_cents    — ticket sales, before tax and fees
  #   tax_cents      — the tax collected, less what refunds gave back; its
  #                    own column, and never in net_cents
  #   fee_cents      — our fee and card processing that came out of the
  #                    organization's sales (what buyers paid on top is not
  #                    the organization's, so it is not counted), with what
  #                    refunds changed of it
  #   net_cents      — what the organization keeps, as in summary
  # The rows add up to summary, so this report and "by show" agree.
  def by_date(grain = "day")
    grain = GRAINS.include?(grain) ? grain : "day"
    (@by_date ||= {})[grain] ||= begin
      by_start = orders.group_by { |order| (day = day_of(order)) && bucket_start(day, grain) }
      buckets(grain).map do |start, finish|
        rows = by_start.fetch(start, [])
        ids = rows.map(&:id)
        row_refunds = ids.flat_map { |id| refunds_by_order.fetch(id, []) }
        DateRow.new(from: start, to: finish, orders: rows.count { |o| o.channel != "comp" },
                    tickets: ids.sum { |id| paid_by_order.fetch(id, []).size }, comps: ids.sum { |id| comps_by_order.fetch(id, []).size },
                    gross_cents: ids.sum { |id| paid_by_order.fetch(id, []).sum { |t| face(t) } },
                    product_cents: ids.sum { |id| items_by_order.fetch(id, []).sum { |i| product_face(i) } },
                    tax_cents: rows.sum(&:tax_cents) - row_refunds.sum(&:tax_cents), fee_cents: fee_cents(rows),
                    refunded_cents: row_refunds.sum(&:amount_cents), net_cents: net_cents(rows, row_refunds))
      end
    end
  end

  # Paid tickets per day of the period, for a chart: by the day they sold,
  # or the day of their show.
  def by_day
    by_date("day").to_h { |row| [ row.from.iso8601, row.tickets ] }
  end

  # The fees that came out of the period's sales (see by_date).
  def total_fee_cents
    fee_cents(orders)
  end

  def to_csv
    require "csv"
    CSV.generate do |csv|
      csv << [ "Show", "Date", "Sold here", "Other sites", "Comps", "Ticket sales", "Other sites' sales", "Products", "Refunded", "You keep", "Money" ]
      by_show.each do |row|
        csv << [ row.listing.display_title, row.listing.show.date_and_time.strftime("%Y-%m-%d %H:%M"), row.tickets, row.outside, row.comps,
                 dollars(row.gross_cents), dollars(row.outside_cents), dollars(row.product_cents), dollars(row.refunded_cents),
                 dollars(row.net_cents), row.money_state ]
      end
      csv << [ "Total", nil, summary.tickets, summary.outside, summary.comps, dollars(summary.gross_cents), dollars(summary.outside_cents),
               dollars(summary.product_cents), dollars(summary.refunded_cents), dollars(summary.net_cents), nil ]
    end
  end

  # Everyone who bought in the period, one row per order.
  def buyer_rows
    orders.sort_by { |o| o.paid_at || Time.at(0) }.map do |order|
      held = held_tickets.select { |t| t.ticket_order_id == order.id }
      BuyerRow.new(name: order.buyer_name, email: order.buyer_email, phone: order.buyer_phone, show: order.ticket_listing.display_title,
                   show_at: order.ticket_listing.show.date_and_time, code: order.code, bought_at: order.paid_at, tickets: held.size,
                   products: items.select { |i| i.ticket_order_id == order.id }.map(&:label).join("; "), total_cents: order.total_cents,
                   channel: Ticketing::ListingStats::CHANNELS.fetch(order.channel, order.channel), status: order.status.humanize)
    end
  end

  def buyers_csv
    require "csv"
    CSV.generate do |csv|
      csv << [ "Name", "Email", "Phone", "Show", "Show date", "Order", "Bought", "Tickets", "Products", "Total", "How", "Status" ]
      buyer_rows.each do |row|
        csv << [ row.name, row.email, row.phone, row.show, row.show_at.strftime("%Y-%m-%d %H:%M"), row.code,
                 row.bought_at&.strftime("%Y-%m-%d %H:%M"), row.tickets, row.products, dollars(row.total_cents), row.channel, row.status ]
      end
    end
  end

  private

  # The period's orders: paid (whatever happened since), by sale day or show day.
  def orders
    @orders ||= begin
      scope = @organization.ticket_orders.where(status: TicketOrder::WAS_PAID).includes(ticket_listing: { show: :location })
      scope = scope.joins(:ticket_listing).where(ticket_listings: { production_id: @production_ids }) if @production_ids
      if basis == "event"
        scope.joins(ticket_listing: :show).where(shows: { date_and_time: from.beginning_of_day..to.end_of_day })
      else
        scope.where(paid_at: from.beginning_of_day..to.end_of_day)
      end.to_a
    end
  end

  # Other sites' tickets for the period's shows (by show day: they have no
  # sale day): { listing_id => { tickets:, cents: } }. Canceled and draft
  # dates left out, as Attendance does.
  def outside_sales
    @outside_sales ||= begin
      scope = TicketOutsideSale.where(organization: @organization).joins(ticket_listing: :show)
                               .where(shows: { canceled: false, date_and_time: from.beginning_of_day..to.end_of_day })
                               .where.not(ticket_listings: { status: %w[draft canceled] })
      scope = scope.where(ticket_listings: { production_id: @production_ids }) if @production_ids
      scope.group(:ticket_listing_id).pluck(:ticket_listing_id, Arel.sql("SUM(tickets_sold)"), Arel.sql("SUM(amount_cents)"))
           .to_h { |id, tickets, cents| [ id, { tickets: tickets.to_i, cents: cents.to_i } ] }
           .select { |_, o| o[:tickets].positive? || o[:cents].positive? }
    end
  end

  # The shows with other-site sales and nothing sold here in the period.
  def outside_listings
    have = orders.map(&:ticket_listing_id).to_set
    missing = outside_sales.keys.reject { |id| have.include?(id) }
    TicketListing.where(id: missing).includes(show: :location).to_a
  end

  def order_ids
    @order_ids ||= orders.map(&:id)
  end

  def held_tickets
    @held_tickets ||= Ticket.joins(:ticket_order).where(ticket_order_id: order_ids, status: Ticket::SOLD_STATUSES)
                            .select("tickets.*, ticket_orders.channel AS order_channel").includes(:ticket_tier).to_a
  end

  def paid_tickets
    @paid_tickets ||= held_tickets.reject { |t| t.order_channel == "comp" }
  end

  def comp_tickets
    @comp_tickets ||= held_tickets.select { |t| t.order_channel == "comp" }
  end

  def items
    @items ||= TicketOrderItem.where(ticket_order_id: order_ids, status: TicketOrderItem::SOLD_STATUSES).to_a
  end

  # Refunds given on the period's orders (whenever they were given).
  def refunds
    @refunds ||= TicketRefund.succeeded.where(ticket_order_id: order_ids).to_a
  end

  def included_tax
    @included_tax ||= TaxLine.where(included: true)
                             .where(taxable_type: "Ticket", taxable_id: held_tickets.map(&:id))
                             .or(TaxLine.where(included: true, taxable_type: "TicketOrderItem", taxable_id: items.map(&:id)))
                             .group(:taxable_type, :taxable_id).sum(:tax_cents)
  end

  def face(ticket)
    ticket.price_cents - ticket.discount_cents - included_tax.fetch([ "Ticket", ticket.id ], 0)
  end

  def product_face(item)
    item.price_cents - included_tax.fetch([ "TicketOrderItem", item.id ], 0)
  end

  def tax_cents(rows)
    rows.sum(&:tax_cents) - refunds.select { |r| rows.any? { |o| o.id == r.ticket_order_id } }.sum(&:tax_cents)
  end

  # What the theater keeps of these orders: as the dashboard counts it.
  def net_cents(rows, row_refunds)
    kept = rows.sum do |order|
      case order.money_path
      when "cocoscout" then order.org_net_cents
      when "cash" then order.total_cents
      else 0
      end
    end
    moved = rows.sum { |order| moved_by_order.fetch(order.id, 0) }
    kept - rows.sum(&:tax_cents) - row_refunds.sum(&:org_debit_cents) + row_refunds.sum(&:tax_cents) - moved
  end

  # What moving tickets to another date took out of each order, without the
  # tax that went with them: { order id => cents }, read once for the period.
  def moved_by_order
    @moved_by_order ||= TicketExchange.where(from_order_id: order_ids).group(:from_order_id)
                                      .pluck(:from_order_id, Arel.sql("SUM(moved_cents)"), Arel.sql("SUM(tax_cents)"))
                                      .to_h { |id, moved, tax| [ id, moved.to_i - tax.to_i ] }
  end

  # Our fee and card processing that came out of these orders' sales. Only
  # money that came through CocoScout has them; what the buyer paid on top
  # (buyer_fee_cents) was never the organization's. A refund moves it both
  # ways: fees given back to the buyer come out of the organization, and
  # our fee that we waived goes back to it. With nothing moved to another
  # date, sales and products less these fees is what the organization keeps.
  def fee_cents(rows)
    rows.sum do |order|
      next 0 unless order.money_path == "cocoscout"

      order.platform_fee_cents + order.processing_cents - order.buyer_fee_cents +
        refunds_by_order.fetch(order.id, []).sum { |refund| refund.fees_cents - refund.platform_fee_waived_cents }
    end
  end

  # The day an order counts on: the day it sold, or the day of its show.
  def day_of(order)
    basis == "event" ? order.ticket_listing.show.date_and_time.to_date : order.paid_at&.in_time_zone&.to_date
  end

  def bucket_start(day, grain)
    start = case grain
    when "week" then day.beginning_of_week
    when "month" then day.beginning_of_month
    else day
    end
    [ start, from ].max
  end

  # Each day, week, or month of the period as [ first day, last day ].
  def buckets(grain)
    (from..to).group_by { |day| bucket_start(day, grain) }.map { |start, days| [ start, days.last ] }
  end

  def paid_by_order = @paid_by_order ||= paid_tickets.group_by(&:ticket_order_id)
  def comps_by_order = @comps_by_order ||= comp_tickets.group_by(&:ticket_order_id)
  def items_by_order = @items_by_order ||= items.group_by(&:ticket_order_id)
  def refunds_by_order = @refunds_by_order ||= refunds.group_by(&:ticket_order_id)

  def money_state(listing)
    if listing.status == "canceled" || listing.show.canceled then "Refunding buyers"
    elsif listing.released_at then "In your balance"
    else "Held for the show"
    end
  end

  def dollars(cents)
    format("%.2f", cents / 100.0)
  end
end
