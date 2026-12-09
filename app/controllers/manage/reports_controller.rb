# frozen_string_literal: true

require "csv"

module Manage
  # Reporting hub for the Pro plan. Every report is scoped to the current
  # organization (through its productions/shows) and gated to the paid tier by
  # Manage::PaidFeatureGate (controller_path "manage/reports" => :reports).
  #
  # Every report action builds a uniform +@report+ hash and renders through the
  # shared "show" template, so all reports look consistent and can be downloaded
  # as CSV (Excel) or printed to PDF (window.print) with no per-report work.
  class ReportsController < Manage::ManageController
    include TicketingPeriods

    TICKET_REPORTS = %i[ticket_sales_by_show ticket_sales_by_date ticket_sales_by_type ticket_sales_by_channel ticket_buyers].freeze
    # How "Ticket Sales by Date" can add its rows up, in the words of its switch.
    DATE_GRAINS = { "day" => "By day", "week" => "By week", "month" => "By month" }.freeze

    before_action :ensure_reports_access
    # Buyers' emails and phones are the organization's to see: its managers
    # and whoever's role gives them Ticketing (they see the orders anyway),
    # never a production-team member, and not a role that only reads Reports.
    before_action -> { redirect_to(manage_reports_path, notice: "Only the organization's managers can see buyers.") unless sees_buyers? }, only: :ticket_buyers

    # Landing-page catalog. Each report links to a built page.
    REPORT_CATALOG = [
      {
        title: "Financials",
        icon: "chart-bar",
        reports: [
          { key: :revenue_by_production, title: "Revenue by Production", description: "Ticket and other revenue totaled per production." },
          { key: :revenue_over_time, title: "Revenue Over Time", description: "Monthly revenue across the last 12 months." },
          { key: :course_revenue, title: "Course Revenue & Fees", description: "Gross, platform fees, and net for every course." }
        ]
      },
      {
        title: "Payouts",
        icon: "dollar-sign",
        reports: [
          { key: :payouts_summary, title: "Payouts Summary", description: "What you've paid out and what's still owed." }
        ]
      },
      {
        title: "Ticketing",
        icon: "ticketing",
        reports: [
          { key: :ticket_sales_by_show, title: "Ticket Sales by Show", description: "Tickets, sales, products, refunds, and what you keep, per show." },
          { key: :ticket_sales_by_date, title: "Ticket Sales by Date", description: "Tickets and money by day, week, or month, by the day sold or the day of the show." },
          { key: :ticket_sales_by_type, title: "Ticket Sales by Type", description: "How each ticket type sold across a period." },
          { key: :ticket_sales_by_channel, title: "Ticket Sales by Channel", description: "Online, your website, the door, and comps." },
          { key: :ticket_buyers, title: "Ticket Buyers", description: "Everyone who bought in a period, with their contact details." },
          { key: :ticket_taxes, title: "Sales Tax", description: "Tax collected on tickets and courses, what's set aside, and marking it paid." }
        ]
      },
      {
        title: "Programming",
        icon: "calendar",
        reports: [
          { key: :events_summary, title: "Events Summary", description: "Shows and events broken down by type and status." },
          { key: :cast_participation, title: "Cast Participation", description: "How many shows each performer and group is in." }
        ]
      }
    ].freeze

    # Route helper for each report key, for the hub cards.
    REPORT_PATH_HELPERS = {
      revenue_by_production: :manage_report_revenue_by_production_path,
      revenue_over_time: :manage_report_revenue_over_time_path,
      course_revenue: :manage_report_course_revenue_path,
      payouts_summary: :manage_report_payouts_summary_path,
      events_summary: :manage_report_events_summary_path,
      cast_participation: :manage_report_cast_participation_path,
      ticket_sales_by_show: :manage_report_ticket_sales_by_show_path,
      ticket_sales_by_date: :manage_report_ticket_sales_by_date_path,
      ticket_sales_by_type: :manage_report_ticket_sales_by_type_path,
      ticket_sales_by_channel: :manage_report_ticket_sales_by_channel_path,
      ticket_buyers: :manage_report_ticket_buyers_path,
      ticket_taxes: :manage_ticket_taxes_path
    }.freeze

    def index
      @report_catalog = REPORT_CATALOG.reject { |group| group[:superadmin_only] && !Current.user&.superadmin? }
    end

    # --- Ticketing: a month or quarter of ticket sales (TicketSalesReport),
    # counted by the day each order was paid or the day of its show.

    def ticket_sales_by_show
      report = ticket_report
      s = report.summary
      rows = report.by_show.map do |row|
        [ "#{row.listing.display_title} · #{row.listing.show.date_and_time.strftime('%a %b %-d')}", row.tickets, row.outside, row.comps,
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
        total_row: [ "Total", s.tickets, s.outside, s.comps, s.gross_cents / 100.0, s.outside_cents / 100.0, s.product_cents / 100.0,
                     s.refunded_cents / 100.0, s.net_cents / 100.0, nil ],
        filters: ticket_filters(report)
      )
    end

    # The same sales a day, a week, or a month at a time, with a chart (the
    # shared line chart): for every production or one of them. A longer
    # period than the other ticket reports offer, so "By month" has months
    # to show. Sales are before tax and fees; Tax has its own column and is
    # never in "You keep".
    def ticket_sales_by_date
      chosen_period
      year = { key: "last-12-months", label: "Last 12 months", from: Date.current.beginning_of_month << 11, to: Date.current.end_of_month }
      @periods = [ @periods.first, year, *@periods.drop(1) ]
      @period = year if params[:period] == year[:key]
      grain = DATE_GRAINS.key?(params[:grain]) ? params[:grain] : "day"
      one = reportable_productions.find_by(id: params[:production_id]) if params[:production_id].present?
      report = TicketSalesReport.new(organization, from: @period[:from], to: @period[:to], basis: params[:basis],
                                                   production_ids: one ? [ one.id ] : (reportable_productions.select(:id) unless reports_org_wide?))
      s = report.summary
      dated = report.by_date(grain)
      rows = dated.select { |row| row.orders.positive? || row.comps.positive? || row.refunded_cents.positive? }.map do |row|
        [ date_row_label(row, grain), row.orders, row.tickets, row.comps, row.gross_cents / 100.0, row.product_cents / 100.0, row.tax_cents / 100.0,
          row.fee_cents / 100.0, row.refunded_cents / 100.0, row.net_cents / 100.0 ]
      end
      kept = { period: @period[:key], basis: report.basis, grain: grain, production_id: one&.id }.compact
      render_report(
        key: :ticket_sales_by_date, title: "Ticket Sales by Date",
        subtitle: "Tickets and money for each day, week, or month, by the day each sale was made or the day of its show. " \
                  "Sales are face value, before tax and fees. Tax has its own column and is never part of what you keep. " \
                  "Fees are our fee and card processing that came out of your sales; what buyers paid on top is not counted.",
        stats: ticket_stats(s),
        columns: [ col(DATE_GRAINS.fetch(grain).delete_prefix("By ").capitalize), col("Orders", :number), col("Tickets sold", :number), col("Comps", :number),
                   col("Ticket sales", :currency), col("Products", :currency), col("Tax", :currency), col("Fees", :currency),
                   col("Refunded", :currency), col("You keep", :currency) ],
        rows: rows,
        total_row: [ @period[:label], s.orders, s.tickets, s.comps, s.gross_cents / 100.0, s.product_cents / 100.0, s.tax_cents / 100.0,
                     report.total_fee_cents / 100.0, s.refunded_cents / 100.0, s.net_cents / 100.0 ],
        chart: {
          period: @period, periods: @periods, basis: report.basis, grain: grain, grains: DATE_GRAINS, production: one,
          productions: reportable_productions.order(:name).pluck(:name, :id), params: kept,
          tickets: dated.to_h { |row| [ row.from.iso8601, row.tickets ] },
          sales: dated.to_h { |row| [ row.from.iso8601, row.gross_cents / 100.0 ] }
        }
      )
    end

    def ticket_sales_by_type
      report = ticket_report
      rows = report.by_type.map { |row| [ row.name, row.tickets, row.gross_cents / 100.0 ] }
      render_report(
        key: :ticket_sales_by_type, title: "Ticket Sales by Type",
        subtitle: "How each ticket type sold, by name across every show. Comps not counted.",
        stats: ticket_stats(report.summary),
        columns: [ col("Ticket type"), col("Tickets", :number), col("Ticket sales", :currency) ],
        rows: rows,
        total_row: [ "Total", rows.sum { |r| r[1] }, rows.sum { |r| r[2] } ],
        filters: ticket_filters(report)
      )
    end

    def ticket_sales_by_channel
      report = ticket_report
      rows = report.by_channel.map { |row| [ row.label, row.orders, row.tickets, row.gross_cents / 100.0 ] }
      render_report(
        key: :ticket_sales_by_channel, title: "Ticket Sales by Channel",
        subtitle: "Where the orders came from: online, your own website, the door, and comps.",
        stats: ticket_stats(report.summary),
        columns: [ col("Channel"), col("Orders", :number), col("Tickets", :number), col("Ticket sales", :currency) ],
        rows: rows,
        total_row: [ "Total", rows.sum { |r| r[1] }, rows.sum { |r| r[2] }, rows.sum { |r| r[3] } ],
        filters: ticket_filters(report)
      )
    end

    def ticket_buyers
      report = ticket_report
      rows = report.buyer_rows.map do |row|
        [ row.name, row.email, row.phone, "#{row.show} · #{row.show_at.strftime('%b %-d')}", row.code, row.bought_at&.strftime("%b %-d"),
          row.tickets, row.products, row.total_cents / 100.0, row.channel, row.status ]
      end
      render_report(
        key: :ticket_buyers, title: "Ticket Buyers",
        subtitle: "Everyone who bought in the period, one row per order.",
        columns: [ col("Name"), col("Email"), col("Phone"), col("Show"), col("Order"), col("Bought"), col("Tickets", :number),
                   col("Products"), col("Total", :currency), col("How"), col("Status") ],
        rows: rows,
        filters: ticket_filters(report)
      )
    end

    def revenue_by_production
      rows = reportable_productions.active.schedulable.order(:name).map do |production|
        financials = show_financials_for(production_ids: [ production.id ])
        [
          production.name,
          financials.size,
          financials.sum { |f| f.ticket_count.to_i },
          financials.sum(&:total_revenue)
        ]
      end
      total_revenue = rows.sum { |r| r[3] }
      total_tickets = rows.sum { |r| r[2] }

      render_report(
        key: :revenue_by_production,
        title: "Revenue by Production",
        subtitle: "Ticket and other revenue totaled per production.",
        columns: [ col("Production"), col("Events", :number), col("Tickets", :number), col("Revenue", :currency) ],
        rows: rows,
        total_row: [ "Total", nil, total_tickets, total_revenue ]
      )
    end

    def revenue_over_time
      show_ids = Show.where(production_id: reportable_productions.select(:id)).select(:id)
      financials = ShowFinancials.where(show_id: show_ids).includes(:show)
      by_month = Hash.new(0.0)
      12.downto(0) { |i| by_month[(Time.zone.today.beginning_of_month - i.months)] = 0.0 }

      financials.each do |f|
        date = f.show&.date_and_time
        next if date.nil?

        month = date.to_date.beginning_of_month
        by_month[month] += f.total_revenue if by_month.key?(month)
      end

      months = by_month.sort_by(&:first)
      rows = months.map { |month, amount| [ month.strftime("%b %Y"), amount ] }

      render_report(
        key: :revenue_over_time,
        title: "Revenue Over Time",
        subtitle: "Monthly revenue across the last 12 months.",
        columns: [ col("Month"), col("Revenue", :currency) ],
        rows: rows,
        total_row: [ "Total", months.sum { |_, amount| amount } ]
      )
    end

    def events_summary
      shows = Show.where(production_id: reportable_productions.select(:id))
      by_type = shows.group(:event_type).count.sort_by { |_, count| -count }

      render_report(
        key: :events_summary,
        title: "Events Summary",
        subtitle: "Shows and events broken down by type and status.",
        stats: [
          { label: "Total events", value: shows.count },
          { label: "Upcoming", value: shows.where(canceled: false).where("date_and_time >= ?", Time.current).count },
          { label: "Past", value: shows.where(canceled: false).where("date_and_time < ?", Time.current).count },
          { label: "Canceled", value: shows.where(canceled: true).count }
        ],
        columns: [ col("Event type"), col("Count", :number) ],
        rows: by_type.map { |type, count| [ (type.presence || "Show").to_s.titleize, count ] },
        total_row: [ "Total", shows.count ]
      )
    end

    def cast_participation
      show_ids = Show.where(production_id: reportable_productions.select(:id)).select(:id)
      assignments = ShowPersonRoleAssignment.where(show_id: show_ids).where.not(assignable_id: nil)

      grouped = assignments.group(:assignable_type, :assignable_id)
      counts = grouped.count
      shows_per = grouped.distinct.count(:show_id)

      people = Person.where(id: counts.keys.select { |type, _| type == "Person" }.map(&:last)).index_by(&:id)
      groups = Group.where(id: counts.keys.select { |type, _| type == "Group" }.map(&:last)).index_by(&:id)

      rows = counts.map do |(type, id), assignment_count|
        entity = type == "Person" ? people[id] : groups[id]
        next if entity.nil?

        [ entity.name, type, shows_per[[ type, id ]].to_i, assignment_count ]
      end.compact.sort_by { |r| -r[2] }

      render_report(
        key: :cast_participation,
        title: "Cast Participation",
        subtitle: "How many shows each performer and group is in.",
        columns: [ col("Name"), col("Type"), col("Shows", :number), col("Role assignments", :number) ],
        rows: rows
      )
    end

    def payouts_summary
      show_ids = Show.where(production_id: reportable_productions.select(:id)).select(:id)
      payouts = ShowPayout.where(show_id: show_ids)

      amount_by_status = payouts.group(:status).sum(:total_payout)
      count_by_status = payouts.group(:status).count
      total_amount = payouts.sum(:total_payout)
      paid_amount = amount_by_status["paid"] || 0

      rows = amount_by_status.sort_by { |_, amount| -amount }.map do |status, amount|
        [ (status.presence || "unknown").to_s.titleize, count_by_status[status].to_i, amount ]
      end

      render_report(
        key: :payouts_summary,
        title: "Payouts Summary",
        subtitle: "What you've paid out and what's still owed.",
        stats: [
          { label: "Total", value: format_currency(total_amount) },
          { label: "Paid", value: format_currency(paid_amount) },
          { label: "Outstanding", value: format_currency(total_amount - paid_amount) }
        ],
        columns: [ col("Status"), col("Payouts", :number), col("Amount", :currency) ],
        rows: rows,
        total_row: [ "Total", payouts.count, total_amount ]
      )
    end

    def course_revenue
      offerings = CourseOffering.where(production_id: reportable_productions.select(:id)).includes(:production)

      rows = offerings.map do |offering|
        confirmed = offering.course_registrations.where(status: "confirmed")
        gross = confirmed.sum(:amount_cents)
        fees = confirmed.sum(:cocoscout_fee_cents)
        next if confirmed.count.zero?

        [ offering.production.name, confirmed.count, gross / 100.0, fees / 100.0, (gross - fees) / 100.0 ]
      end.compact.sort_by { |r| -r[2] }

      render_report(
        key: :course_revenue,
        title: "Course Revenue & Fees",
        subtitle: "Gross, platform fees, and net for every course.",
        columns: [ col("Course"), col("Registrations", :number), col("Gross", :currency), col("Platform fees", :currency), col("Net", :currency) ],
        rows: rows,
        total_row: [ "Total", rows.sum { |r| r[1] }, rows.sum { |r| r[2] }, rows.sum { |r| r[3] }, rows.sum { |r| r[4] } ]
      )
    end

    private

    def organization
      Current.organization
    end

    # The period and basis chosen (TicketingPeriods), scoped to the
    # productions this person may report on.
    def ticket_report
      chosen_period
      TicketSalesReport.new(organization, from: @period[:from], to: @period[:to], basis: params[:basis],
                                          production_ids: (reportable_productions.select(:id) unless reports_org_wide?))
    end

    def ticket_stats(s)
      [
        { label: "Tickets sold", value: s.tickets },
        { label: "Ticket sales", value: format_currency(s.gross_cents / 100.0) },
        { label: "Refunded", value: format_currency(s.refunded_cents / 100.0) },
        { label: "You keep", value: format_currency(s.net_cents / 100.0) }
      ]
    end

    # The period and basis selectors above a ticket report; the CSV keeps them.
    def ticket_filters(report)
      { period: @period, periods: @periods, basis: report.basis, params: { period: @period[:key], basis: report.basis } }
    end

    # A row's first cell on "Ticket Sales by Date", in full words: a day, the
    # days of a week, or a month.
    def date_row_label(row, grain)
      # A period that runs across two years says which year each row is in.
      year = @period[:from].year == @period[:to].year ? "" : ", %Y"
      case grain
      when "month" then row.from.strftime("%B %Y")
      when "week"
        if row.from == row.to then row.from.strftime("%A, %B %-d#{year}")
        elsif row.from.month == row.to.month then "#{row.from.strftime('%B %-d')} to #{row.to.strftime("%-d#{year}")}"
        else "#{row.from.strftime('%B %-d')} to #{row.to.strftime("%B %-d#{year}")}"
        end
      else row.from.strftime("%A, %B %-d#{year}")
      end
    end

    # Reports are open to org owners/managers (org-wide) AND to production-team
    # members who hold a per-production permission (scoped to just those
    # productions). Everyone else is bounced. The paid-tier check still applies
    # via Manage::PaidFeatureGate.
    def ensure_reports_access
      return if reports_org_wide? || own_production_ids.exists?

      redirect_to manage_path, notice: "You do not have permission to access that page."
    end

    # True when the user should see every production in the org (owner/manager or
    # superadmin). False for production-team members, who get a scoped view.
    def reports_org_wide?
      Current.user&.superadmin? || organization&.manageable_by?(Current.user) ||
        OrganizationAccess.role_gives?(Current.user, organization, :reports)
    end

    def sees_buyers?
      Current.user&.superadmin? || organization&.manageable_by?(Current.user) ||
        OrganizationAccess.role_gives?(Current.user, organization, :ticketing)
    end

    # IDs of productions in this org the current user has a direct role on.
    def own_production_ids
      Current.user.production_permissions
             .joins(:production)
             .where(productions: { organization_id: organization.id })
             .select(:production_id)
    end

    # The set of productions every report is built from — all of them for
    # owners/managers, only the user's own for production-team members.
    def reportable_productions
      @reportable_productions ||= begin
        scope = organization.productions
        reports_org_wide? ? scope : scope.where(id: own_production_ids)
      end
    end

    # Column descriptor: label + value format (:text, :number, :currency).
    def col(label, format = :text)
      { label: label, format: format }
    end

    # Build the uniform report and respond as HTML (shared template) or CSV.
    def render_report(key:, title:, subtitle:, columns:, rows:, total_row: nil, stats: [], filters: nil, chart: nil)
      @report = {
        key: key,
        title: title,
        subtitle: subtitle,
        stats: stats,
        columns: columns,
        rows: rows,
        total_row: total_row,
        filters: filters,
        chart: chart,
        filename: key.to_s.dasherize,
        csv_path: send(REPORT_PATH_HELPERS.fetch(key), format: :csv, **((filters || chart)&.fetch(:params, {}) || {}))
      }

      respond_to do |format|
        format.html { render :show }
        format.csv { send_data report_to_csv(@report), filename: "#{@report[:filename]}-#{Date.current.iso8601}.csv", type: "text/csv" }
      end
    end

    def report_to_csv(report)
      CSV.generate do |csv|
        csv << report[:columns].map { |c| c[:label] }
        report[:rows].each do |row|
          csv << row.each_with_index.map { |value, i| csv_cell(value, report[:columns][i]) }
        end
        if report[:total_row]
          csv << report[:total_row].each_with_index.map { |value, i| csv_cell(value, report[:columns][i]) }
        end
      end
    end

    # Raw values for CSV (numbers stay numeric; currency as a plain number).
    def csv_cell(value, _column)
      value
    end

    def format_currency(amount)
      "$#{ActiveSupport::NumberHelper.number_to_delimited(format('%.2f', amount.to_f))}"
    end

    # ShowFinancials scoped to the org (optionally to specific productions).
    def show_financials_for(production_ids: nil)
      ids = production_ids || reportable_productions.select(:id)
      show_ids = Show.where(production_id: ids).select(:id)
      ShowFinancials.where(show_id: show_ids).to_a
    end
  end
end
