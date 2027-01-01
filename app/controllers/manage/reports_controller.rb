# frozen_string_literal: true

module Manage
  # Reports: every section's reports in one place (ReportCatalog), on Pro
  # (Manage::PaidFeatureGate, controller_path "manage/reports" => :reports).
  # Each section's reports are listed when the organization uses what they
  # read and this person reads that section; the catalog decides both, and
  # every report here is refused to anyone it doesn't open to.
  #
  # Every report action builds a uniform report and renders it through the
  # shared report page (Manage::ReportPage), so each looks and works the same
  # way, prints, and downloads as a spreadsheet with no per-report work.
  class ReportsController < Manage::ManageController
    include Manage::ReportPage

    CONTRACT_VIEWS = { "contract" => "By contract", "contractor" => "By contractor" }.freeze
    PAYMENT_DIRECTIONS = { "in" => "Coming in", "out" => "Going out" }.freeze
    PAYMENT_STATES = { "due" => "Still due", "overdue" => "Overdue", "paid" => "Paid" }.freeze
    # The day a ticket sale counts on (TicketSalesReport::BASES).
    BASES = { "sale" => "The day it sold", "event" => "The day of the show" }.freeze
    # A show's payout, in plain words (ShowPayout::STATUSES).
    PAYOUT_STATES = { "awaiting_payout" => "Still to pay", "paid" => "Paid" }.freeze

    before_action :ensure_reports_open, only: :index
    before_action -> { ensure_report_readable(action_name) }, except: :index

    def index
      @sections = report_catalog.sections
    end

    # --- Ticketing: a period of ticket sales (TicketSalesReport), counted by
    # the day each order was paid or the day of its show.

    def ticket_sales_by_show
      report = ticket_report
      s = report.summary
      rows = report.by_show.map do |row|
        [ "#{row.listing.display_title} · #{full_day(row.listing.show.date_and_time)}", row.tickets, row.outside, row.comps,
          row.gross_cents / 100.0, row.outside_cents / 100.0, row.product_cents / 100.0, row.refunded_cents / 100.0, row.net_cents / 100.0,
          row.money_state ]
      end
      render_report(
        key: :ticket_sales_by_show, title: "Ticket Sales by Show",
        subtitle: "Tickets, sales, products, refunds, and what you keep, per show, with what sold on other sites. " \
                  "Sales are face value, before fees and tax. Other sites count by the day of the show.",
        stats: [
          { label: "Tickets sold", value: s.tickets + s.outside },
          { label: "Ticket sales", value: format_currency((s.gross_cents + s.outside_cents) / 100.0) },
          { label: "Refunded", value: format_currency(s.refunded_cents / 100.0) },
          { label: "You keep", value: format_currency(s.net_cents / 100.0) }
        ],
        columns: [ col("Show"), col("Sold here", :number), col("Other sites", :number), col("Comps", :number), col("Ticket sales", :currency),
                   col("Other sites' sales", :currency), col("Products", :currency), col("Refunded", :currency), col("You keep", :currency), col("Money") ],
        rows: rows,
        total_row: [ @period[:label], s.tickets, s.outside, s.comps, s.gross_cents / 100.0, s.outside_cents / 100.0, s.product_cents / 100.0,
                     s.refunded_cents / 100.0, s.net_cents / 100.0, nil ],
        switches: ticket_switches(report)
      )
    end

    # The same sales a day, a week, or a month at a time, with a chart: for
    # every production or one of them. Sales are before tax and fees; Tax
    # has its own column and is never in "You keep".
    def ticket_sales_by_date
      grain = report_grain("day")
      one = organization.productions.find_by(id: params[:production_id]) if params[:production_id].present?
      report = ticket_report(production_ids: one && [ one.id ])
      s = report.summary
      dated = report.by_date(grain)
      rows = dated.select { |row| row.orders.positive? || row.comps.positive? || row.refunded_cents.positive? }.map do |row|
        [ date_label(row.from, row.to, grain), row.orders, row.tickets, row.comps, row.gross_cents / 100.0, row.product_cents / 100.0,
          row.tax_cents / 100.0, row.fee_cents / 100.0, row.refunded_cents / 100.0, row.net_cents / 100.0 ]
      end
      productions = organization.productions.order(:name).pluck(:name, :id)
      render_report(
        key: :ticket_sales_by_date, title: "Ticket Sales by Date",
        subtitle: "Tickets and money for each day, week, or month, by the day each sale was made or the day of its show. " \
                  "Sales are face value, before tax and fees. Tax has its own column and is never part of what you keep. " \
                  "Fees are our fee and card processing that came out of your sales; what buyers paid on top is not counted.",
        stats: ticket_stats(s),
        columns: [ col(GRAINS.fetch(grain).delete_prefix("By ").capitalize), col("Orders", :number), col("Tickets sold", :number), col("Comps", :number),
                   col("Ticket sales", :currency), col("Products", :currency), col("Tax", :currency), col("Fees", :currency),
                   col("Refunded", :currency), col("You keep", :currency) ],
        rows: rows,
        total_row: [ @period[:label], s.orders, s.tickets, s.comps, s.gross_cents / 100.0, s.product_cents / 100.0, s.tax_cents / 100.0,
                     report.total_fee_cents / 100.0, s.refunded_cents / 100.0, s.net_cents / 100.0 ],
        switches: ticket_switches(
          report, keep: { grain: grain, production_id: one&.id }, empty: "No tickets were sold in this period.",
          dropdowns: [
            grain_dropdown(grain),
            *([ { label: "Production", name: "production_id", selected: one&.id.to_s,
                  options: [ { value: nil, text: "Every production" } ] + productions.map { |name, id| { value: id, text: name } } } ] if productions.size > 1)
          ],
          charts: [
            { title: "Tickets sold", data: dated.to_h { |row| [ row.from.iso8601, row.tickets ] }, label: "tickets", singular: "ticket" },
            { title: "Ticket sales", data: dated.to_h { |row| [ row.from.iso8601, row.gross_cents / 100.0 ] }, label: "ticket sales", format: "money" }
          ]
        )
      )
    end

    def ticket_sales_by_type
      report = ticket_report
      rows = report.by_type.map { |row| [ row.name, row.tickets, row.average_cents / 100.0, row.gross_cents / 100.0 ] }
      choices = report.pwyc_choices
      stats = ticket_stats(report.summary)
      if choices
        # Pay what you can sold: how many, and what they paid on average.
        stats = stats.first(2) + [
          { label: "Pay what you can tickets", value: choices.tickets },
          { label: "Average paid, Pay what you can", value: format_currency(choices.average_cents / 100.0),
            note: (choices.minimums.any?(&:positive?) ? "Minimum #{choices.minimums.reject(&:zero?).map { |c| format_currency(c / 100.0) }.to_sentence(two_words_connector: ' or ', last_word_connector: ', or ')}" : "No minimum") }
        ]
        @pwyc_choices = choices
      end
      total_tickets = rows.sum { |r| r[1] }
      total_cents = rows.sum { |r| r[3] }
      render_report(
        key: :ticket_sales_by_type, title: "Ticket Sales by Type",
        subtitle: "How each ticket type sold, by name across every show. Comps not counted.",
        stats: stats,
        columns: [ col("Ticket type"), col("Tickets", :number), col("Average paid", :currency), col("Ticket sales", :currency) ],
        rows: rows,
        total_row: [ @period[:label], total_tickets, (total_tickets.positive? ? (total_cents / total_tickets).round(2) : 0), total_cents ],
        switches: ticket_switches(report)
      )
    end

    def ticket_sales_by_channel
      report = ticket_report
      rows = report.by_channel.map { |row| [ row.label, row.orders, row.tickets, row.gross_cents / 100.0 ] }
      render_report(
        key: :ticket_sales_by_channel, title: "Ticket Sales by Channel",
        subtitle: "Where the orders came from: online, your own website, your tools, sales at the door, comps, passes, and group sales.",
        stats: ticket_stats(report.summary),
        columns: [ col("Channel"), col("Orders", :number), col("Tickets", :number), col("Ticket sales", :currency) ],
        rows: rows,
        total_row: [ @period[:label], rows.sum { |r| r[1] }, rows.sum { |r| r[2] }, rows.sum { |r| r[3] } ],
        switches: ticket_switches(report)
      )
    end

    def ticket_buyers
      report = ticket_report
      buyers = report.buyer_rows
      rows = buyers.map do |row|
        [ row.name, row.email, row.phone, "#{row.show} · #{full_day(row.show_at)}", row.code, row.bought_at && full_day(row.bought_at),
          row.tickets, row.products, row.total_cents / 100.0, row.channel, row.status ]
      end
      render_report(
        key: :ticket_buyers, title: "Ticket Buyers",
        subtitle: "Everyone who bought tickets in the period, one row per order, with their contact details.",
        stats: [
          { label: "Orders", value: buyers.size },
          { label: "Buyers", value: buyers.map { |row| row.email.to_s.downcase.presence || row.name }.uniq.size },
          { label: "Tickets", value: buyers.sum(&:tickets) },
          { label: "Total", value: format_currency(buyers.sum(&:total_cents) / 100.0) }
        ],
        columns: [ col("Name"), col("Email"), col("Phone"), col("Show"), col("Order"), col("Bought"), col("Tickets", :number),
                   col("Products"), col("Total", :currency), col("How"), col("Status") ],
        rows: rows,
        switches: ticket_switches(report)
      )
    end

    # Gift certificates issued, used, and still out, by batch
    # (GiftCertificatesReport), by the day each was issued.
    def gift_certificates
      report_period(default: "all", all_time: true)
      report = GiftCertificatesReport.new(organization, from: @period[:from], to: @period[:to])
      rows = report.rows.map do |row|
        [ row.batch ? { text: row.name, path: manage_ticket_gift_certificate_batch_path(row.batch) } : row.name,
          row.worth, row.issued, row.used, row.expired, row.still_out, row.taken_off_cents / 100.0 ]
      end
      render_report(
        key: :gift_certificates, title: "Gift Certificates",
        subtitle: "Gift certificates issued in the period, by batch: how many were used, how many expired unused, and how many are still out. Voided certificates aren't counted.",
        stats: [
          { label: "Issued", value: report.issued },
          { label: "Used", value: report.used },
          { label: "Still out", value: report.still_out },
          { label: "Taken off orders", value: format_currency(report.taken_off_cents / 100.0) }
        ],
        columns: [ col("Batch"), col("Each is worth"), col("Issued", :number), col("Used", :number), col("Expired unused", :number),
                   col("Still out", :number), col("Taken off orders", :currency) ],
        rows: rows,
        total_row: [ @period[:label], nil, report.issued, report.used, report.rows.sum(&:expired), report.still_out, report.taken_off_cents / 100.0 ],
        switches: report_switches(empty: "No gift certificates were issued in this period.")
      )
    end

    # Ticketing's donations (DonationsReport), by the day each was given: one
    # row each, refunded ones kept and marked, with the donor's details.
    def donations
      report_period(default: nil, all_time: true)
      report = DonationsReport.new(organization, from: @period[:from], to: @period[:to], days: true,
                                                 production: params[:production], how: params[:how])
      donations = report.donations.to_a
      s = report.summary
      rows = donations.map do |donation|
        [ donation.paid_at && full_day(donation.paid_at), donation.donor_name.presence || "No name", donation.donor_email, donation.for_words,
          donation.how_words, donation.total_cents / 100.0, donation.fees_covered? ? "Yes" : "No", donation.org_net_cents / 100.0,
          donation.status == "refunded" ? "Refunded" : "Given",
          donation.ticket_order ? { text: donation.ticket_order.code, path: manage_ticket_order_path(donation.ticket_order) } : nil ]
      end
      given = donations.reject { |donation| donation.status == "refunded" }
      production_options = [ { value: nil, text: "Every production" } ] + report.productions.map { |p| { value: p.id, text: p.name } } +
                           (report.page_donations? ? [ { value: DonationsReport::PAGE, text: "The donation page" } ] : [])
      how_options = [ { value: nil, text: "Online and at the door" } ] + DonationsReport::HOW_LABELS.map { |key, words| { value: key, text: words } }
      render_report(
        key: :donations, title: "Donations",
        subtitle: "Every donation given in the period, by the day it was given. A refunded donation stays on the list, marked, and isn't counted in the totals.",
        stats: [
          { label: "Donations", value: s.count },
          { label: "Given", value: format_currency(s.given_cents / 100.0) },
          { label: "You received", value: format_currency(s.received_cents / 100.0) },
          { label: "Average donation", value: s.count.zero? ? "None" : format_currency(s.average_cents / 100.0) }
        ],
        columns: [ col("Given on"), col("From"), col("Email"), col("For"), col("How"), col("Donated", :currency), col("Fees covered"),
                   col("You received", :currency), col("Status"), col("Order") ],
        rows: rows,
        total_row: [ @period[:label], nil, nil, nil, nil, given.sum(&:total_cents) / 100.0, nil, given.sum(&:org_net_cents) / 100.0, nil, nil ],
        switches: report_switches(
          keep: { production: report.production_key, how: report.how }, empty: "Nothing was given in this period.",
          dropdowns: [
            *([ { label: "Production", name: "production", selected: report.production_key.to_s, options: production_options } ] if production_options.size > 2),
            { label: "Online or at the door", name: "how", selected: report.how.to_s, options: how_options }
          ],
          charts: [ { title: "Donations given", data: report.daily, label: "donations", singular: "donation" } ]
        )
      )
    end

    # --- Money: what each show's financials say came in (ShowFinancials,
    # filled in by ticket sales and settling up), by the day of each show,
    # and what its payout says went out (ShowPayout).

    def revenue_by_production
      report_period(default: "all")
      by_production = period_financials.group_by { |financials| financials.show.production }
      rows = by_production.sort_by { |production, _| production.name.to_s.downcase }.map do |production, list|
        [ production.name, list.size, list.sum { |f| f.ticket_count.to_i }, list.sum(&:total_revenue) ]
      end
      render_report(
        key: :revenue_by_production, title: "Show Revenue by Production",
        subtitle: "Each production's ticket and other revenue in the period, as its shows' financials record it, by the day of each show. " \
                  "Your books' profit and loss is in Books.",
        stats: [
          { label: "Productions", value: rows.size },
          { label: "Events", value: rows.sum { |r| r[1] } },
          { label: "Tickets", value: rows.sum { |r| r[2] } },
          { label: "Revenue", value: format_currency(rows.sum { |r| r[3] }) }
        ],
        columns: [ col("Production"), col("Events", :number), col("Tickets", :number), col("Revenue", :currency) ],
        rows: rows,
        total_row: [ @period[:label], rows.sum { |r| r[1] }, rows.sum { |r| r[2] }, rows.sum { |r| r[3] } ],
        switches: report_switches
      )
    end

    # Show revenue a day, a week, or a month at a time, with a chart. Its
    # address is still /revenue-over-time, its name before it was by date
    # like the other reports by date.
    def revenue_over_time
      report_period(default: "last-12-months")
      grain = report_grain("month")
      financials = period_financials
      days = financials.map { |f| f.show.date_and_time.to_date }
      first = @period[:from] || days.min
      dated = date_buckets(first, @period[:to] || days.max, grain)
      by_start = financials.group_by { |f| bucket_start(f.show.date_and_time.to_date, grain, first) }
      figures = dated.map do |start, finish|
        list = by_start.fetch(start, [])
        [ start, finish, list.size, list.sum { |f| f.ticket_count.to_i }, list.sum(&:total_revenue) ]
      end
      render_report(
        key: :revenue_over_time, title: "Show Revenue by Date",
        subtitle: "Ticket and other revenue for each day, week, or month, as each show's financials record it, by the day of the show. " \
                  "Your books' profit and loss is in Books.",
        stats: [
          { label: "Events", value: financials.size },
          { label: "Tickets", value: financials.sum { |f| f.ticket_count.to_i } },
          { label: "Revenue", value: format_currency(financials.sum(&:total_revenue)) }
        ],
        columns: [ col(GRAINS.fetch(grain).delete_prefix("By ").capitalize), col("Events", :number), col("Tickets", :number), col("Revenue", :currency) ],
        rows: figures.select { |figure| figure[2].positive? }.map { |start, finish, *rest| [ date_label(start, finish, grain), *rest ] },
        total_row: [ @period[:label], financials.size, financials.sum { |f| f.ticket_count.to_i }, financials.sum(&:total_revenue) ],
        switches: report_switches(
          keep: { grain: grain }, dropdowns: [ grain_dropdown(grain) ], empty: "No show in this period has any revenue.",
          charts: [ { title: "Revenue", data: figures.to_h { |start, _, _, _, revenue| [ start.iso8601, revenue.to_f ] }, label: "revenue", format: "money" } ]
        )
      )
    end

    def payouts_summary
      report_period(default: "all")
      payouts = ShowPayout.where(show_id: period_shows.select(:id))
      amount_by_status = payouts.group(:status).sum(:total_payout)
      count_by_status = payouts.group(:status).count
      total_amount = amount_by_status.values.sum
      paid_amount = amount_by_status["paid"] || 0
      rows = amount_by_status.sort_by { |_, amount| -amount }.map do |status, amount|
        [ PAYOUT_STATES.fetch(status.to_s, status.to_s.humanize.presence || "Not worked out"), count_by_status[status].to_i, amount ]
      end
      render_report(
        key: :payouts_summary, title: "Payouts Summary",
        subtitle: "What the shows in the period have paid out and what's still owed, by the day of each show.",
        stats: [
          { label: "Total", value: format_currency(total_amount) },
          { label: "Paid", value: format_currency(paid_amount) },
          { label: "Still to pay", value: format_currency(total_amount - paid_amount) }
        ],
        columns: [ col("Status"), col("Payouts", :number), col("Amount", :currency) ],
        rows: rows,
        total_row: [ @period[:label], count_by_status.values.sum, total_amount ],
        switches: report_switches
      )
    end

    # --- Shows and casting.

    def events_summary
      report_period(default: "all")
      shows = period_shows
      by_type = shows.group(:event_type).count.sort_by { |_, count| -count }
      live = shows.where(canceled: false)
      render_report(
        key: :events_summary, title: "Events Summary",
        subtitle: "The shows and events in the period by type, and how many are upcoming, past, and canceled.",
        stats: [
          { label: "Events", value: shows.count },
          { label: "Upcoming", value: live.where(date_and_time: Time.current..).count },
          { label: "Past", value: live.where(date_and_time: ...Time.current).count },
          { label: "Canceled", value: shows.where(canceled: true).count }
        ],
        columns: [ col("Event type"), col("Events", :number) ],
        rows: by_type.map { |type, count| [ (type.presence || "Show").to_s.titleize, count ] },
        total_row: [ @period[:label], shows.count ],
        switches: report_switches
      )
    end

    def cast_participation
      report_period(default: "all")
      assignments = ShowPersonRoleAssignment.where(show_id: period_shows.select(:id)).where.not(assignable_id: nil)
      grouped = assignments.group(:assignable_type, :assignable_id)
      counts = grouped.count
      shows_per = grouped.distinct.count(:show_id)
      people = Person.where(id: counts.keys.select { |type, _| type == "Person" }.map(&:last)).index_by(&:id)
      rows = counts.filter_map do |(type, id), assignment_count|
        entity = people[id] if type == "Person"
        next if entity.nil?

        [ entity.name, shows_per[[ type, id ]].to_i, assignment_count ]
      end.sort_by { |r| [ -r[1], r[0].to_s.downcase ] }
      render_report(
        key: :cast_participation, title: "Cast Participation",
        subtitle: "How many of the period's shows each performer is in, and how many roles that adds up to.",
        stats: [
          { label: "Performers", value: rows.size },
          { label: "Shows cast", value: assignments.distinct.count(:show_id) },
          { label: "Role assignments", value: rows.sum { |r| r[2] } }
        ],
        columns: [ col("Name"), col("Shows", :number), col("Role assignments", :number) ],
        rows: rows,
        total_row: [ @period[:label], nil, rows.sum { |r| r[2] } ],
        switches: report_switches
      )
    end

    # --- Contracts (ContractReport): every live contract's money for a
    # period, the same numbers the Money hub counts, and its dates.

    CONTRACT_MONEY_WORDS = "Money in is what the contract brought in: the tickets you sold for it and what the contractor paid you. " \
                           "Money out is what you paid them or handed back. Money counts on the day of the show or the day a payment is for, " \
                           "once that day has come or it's paid."

    def contract_money_by_date
      report_period(default: "last-12-months")
      grain = report_grain("month")
      report = contract_report
      dated = report.by_date(grain)
      render_report(
        key: :contract_money_by_date, title: "Contract Money by Date",
        subtitle: "Your contracts' dates and money for each day, week, or month. #{CONTRACT_MONEY_WORDS}",
        stats: contract_stats(report.summary),
        columns: [ col(GRAINS.fetch(grain).delete_prefix("By ").capitalize), *contract_money_columns ],
        rows: dated.select(&:any?).map { |row| [ date_label(row.from, row.to, grain), *contract_figures(row) ] },
        total_row: [ @period[:label], *contract_figures(report.summary) ],
        switches: report_switches(
          keep: { grain: grain }, dropdowns: [ grain_dropdown(grain) ], empty: "No contract has money in this period.",
          charts: [
            { title: "Money in", data: dated.to_h { |row| [ row.from.iso8601, row.money_in ] }, label: "money in", format: "money" },
            { title: "You keep", data: dated.to_h { |row| [ row.from.iso8601, row.keep ] }, label: "you keep", format: "money" }
          ]
        )
      )
    end

    def contract_money_by_contract
      report_period(default: "last-12-months")
      view = CONTRACT_VIEWS.key?(params[:view]) ? params[:view] : "contract"
      report = contract_report
      rows =
        if view == "contractor"
          report.by_contractor.map { |row| [ row.key.name, row.contracts, *contract_figures(row) ] }
        else
          report.by_contract.map do |row|
            [ { text: report.label(row.key), path: manage_contract_path(row.key) }, row.key.status.humanize, *contract_figures(row) ]
          end
        end
      render_report(
        key: :contract_money_by_contract, title: "Contract Money by Contract",
        subtitle: "Each contract with a date or money in the period, or each contractor's contracts together, the most kept first. #{CONTRACT_MONEY_WORDS}",
        stats: contract_stats(report.summary),
        columns: [ col(view == "contractor" ? "Contractor" : "Contract"), (view == "contractor" ? col("Contracts", :number) : col("State")),
                   *contract_money_columns ],
        rows: rows,
        total_row: [ @period[:label], nil, *contract_figures(report.summary) ],
        switches: report_switches(
          keep: { view: view },
          dropdowns: [ { label: "Show", name: "view", selected: view, options: CONTRACT_VIEWS.map { |value, words| { value: value, text: words } } } ]
        )
      )
    end

    # Every payment due in the period on a live contract, the earliest first.
    def contract_payments
      report_period(default: nil)
      direction = PAYMENT_DIRECTIONS.key?(params[:direction]) ? params[:direction] : nil
      state = PAYMENT_STATES.key?(params[:state]) ? params[:state] : nil
      scope = ContractPayment.joins(:contract)
                             .where(contracts: { organization_id: organization.id, status: %w[active completed] })
                             .where.not(status: "cancelled")
                             .includes(:show, { payout_contribution: :payout_batch }, contract: :production)
      scope = scope.where(due_date: @period[:from]..@period[:to]) if @period[:from]
      payments = scope.order(:due_date, :id).to_a
      totals = contract_payment_totals(payments)
      payments = payments.select { |p| direction == "in" ? p.direction_incoming? : p.direction_outgoing? } if direction
      payments = payments.select { |p| contract_payment_state(p) == state } if state
      label = ContractReport.new(organization)
      render_report(
        key: :contract_payments, title: "Contract Payments",
        subtitle: "Every contract payment due in the period, coming in or going out, and where it stands. " \
                  "A payment already in a payout run is on its way, so it isn't overdue.",
        stats: [
          { label: "Received", value: format_currency(totals[:received]) },
          { label: "Still to collect", value: format_currency(totals[:to_collect]) },
          { label: "Paid out", value: format_currency(totals[:paid_out]) },
          { label: "Still to pay", value: format_currency(totals[:to_pay]) }
        ],
        columns: [ col("Due"), col("Contract"), col("For"), col("Money"), col("Amount", :currency), col("Where it stands") ],
        rows: payments.map do |p|
          [ p.due_date.strftime(p.due_date.year == Date.current.year ? "%B %-d" : "%B %-d, %Y"),
            { text: label.label(p.contract), path: manage_contract_path(p.contract) },
            p.description.presence || "Payment",
            p.direction_incoming? ? "Coming in" : "Going out",
            (p.amount_tbd? && p.amount.to_f.zero? ? nil : p.amount.to_f),
            contract_payment_words(p) ]
        end,
        switches: report_switches(
          keep: { direction: direction, state: state },
          dropdowns: [
            { label: "Money", name: "direction", selected: direction.to_s,
              options: [ { value: nil, text: "Both ways" } ] + PAYMENT_DIRECTIONS.map { |value, words| { value: value, text: words } } },
            { label: "Where it stands", name: "state", selected: state.to_s,
              options: [ { value: nil, text: "Any" } ] + PAYMENT_STATES.map { |value, words| { value: value, text: words } } }
          ]
        )
      )
    end

    def contract_dates_by_room
      report_period(default: "last-12-months")
      report = contract_report
      rooms = report.by_room
      types = report.event_types
      render_report(
        key: :contract_dates_by_room, title: "Contract Dates by Room",
        subtitle: "How many dates each room is booked for contracts in the period, upcoming ones too, by kind of event.",
        stats: [
          { label: "Dates booked", value: rooms.sum { |r| r[:dates] } },
          { label: "Rooms", value: rooms.count { |r| r[:room] != "No room" } },
          { label: "Contracts", value: report.dates.count { |_, entries| entries.any? } }
        ],
        columns: [ col("Room"), col("Dates", :number), *types.map { |type| col(ContractDates.label(type).pluralize, :number) }, col("Contracts", :number) ],
        rows: rooms.map { |r| [ r[:room], r[:dates], *types.map { |type| r[:by_type][type].to_i }, r[:contracts] ] },
        total_row: [ @period[:label], rooms.sum { |r| r[:dates] }, *types.map { |type| rooms.sum { |r| r[:by_type][type].to_i } }, nil ],
        switches: report_switches
      )
    end

    private

    def organization
      Current.organization
    end

    # Reports opens for whoever reads at least one report (ReportCatalog).
    # PaidFeatureGate has already kept it the organization's managers' and
    # its roles'.
    def ensure_reports_open
      return if report_catalog.opens?

      redirect_to manage_path, notice: "Reports isn't open to you. One of your organization's managers can give you access."
    end

    # A day in full words, with the year when it isn't this year.
    def full_day(time)
      time.strftime(time.year == Date.current.year ? "%A, %B %-d" : "%A, %B %-d, %Y")
    end

    # --- Ticket report pieces.

    # The period and basis chosen. Ticket reports have no "All time": a
    # report covers a month, a quarter, or the last 12 months.
    def ticket_report(production_ids: nil)
      report_period(default: nil, all_time: false)
      TicketSalesReport.new(organization, from: @period[:from], to: @period[:to], basis: params[:basis], production_ids: production_ids)
    end

    def ticket_stats(s)
      [
        { label: "Tickets sold", value: s.tickets },
        { label: "Ticket sales", value: format_currency(s.gross_cents / 100.0) },
        { label: "Refunded", value: format_currency(s.refunded_cents / 100.0) },
        { label: "You keep", value: format_currency(s.net_cents / 100.0) }
      ]
    end

    # The period, the day a sale counts on, and the report's own switches.
    def ticket_switches(report, keep: {}, dropdowns: [], charts: [], empty: nil)
      basis = { label: "Count each sale by", name: "basis", selected: report.basis, options: BASES.map { |value, words| { value: value, text: words } } }
      report_switches(keep: { basis: report.basis }.merge(keep), dropdowns: [ basis, *dropdowns ], charts: charts, empty: empty)
    end

    # --- Money and show report pieces: the organization's shows in the
    # period, by the day of each show.

    def period_shows
      shows = Show.where(production_id: organization.productions.select(:id))
      return shows unless @period[:from]

      shows.where(date_and_time: @period[:from].beginning_of_day..@period[:to].end_of_day)
    end

    def period_financials
      ShowFinancials.where(show_id: period_shows.select(:id)).includes(show: :production).to_a
    end

    # --- Contract report pieces.

    def contract_report
      ContractReport.new(organization, from: @period[:from], to: @period[:to])
    end

    def contract_money_columns
      [ col("Dates", :number), col("Money in", :currency), col("Money out", :currency), col("You keep", :currency) ]
    end

    def contract_figures(row)
      [ row.dates, row.money_in, row.money_out, row.keep ]
    end

    def contract_stats(summary)
      [
        { label: "Dates", value: summary.dates },
        { label: "Money in", value: format_currency(summary.money_in) },
        { label: "Money out", value: format_currency(summary.money_out) },
        { label: "You keep", value: format_currency(summary.keep) }
      ]
    end

    def contract_payment_state(payment)
      if payment.status_paid? then "paid"
      elsif payment.late? then "overdue"
      else "due"
      end
    end

    def contract_payment_words(payment)
      if payment.status_paid?
        payment.paid_date ? "Paid #{payment.paid_date.strftime(payment.paid_date.year == Date.current.year ? '%B %-d' : '%B %-d, %Y')}" : "Paid"
      elsif payment.payout_stage == :in_flight then "In a payout run"
      elsif payment.amount_tbd? && payment.amount.to_f.zero? then payment.late? ? "Overdue, amount to come" : "Amount to come"
      elsif payment.late? then "Overdue"
      else "Due"
      end
    end

    def contract_payment_totals(payments)
      sum = ->(list) { list.sum { |p| p.amount.to_f }.round(2) }
      incoming, outgoing = payments.partition(&:direction_incoming?)
      { received: sum.(incoming.select(&:status_paid?)), to_collect: sum.(incoming.reject(&:status_paid?)),
        paid_out: sum.(outgoing.select(&:status_paid?)), to_pay: sum.(outgoing.reject(&:status_paid?)) }
    end
  end
end
