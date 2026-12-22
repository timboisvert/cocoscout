# frozen_string_literal: true

require "csv"

module Manage
  # The one report page (views/manage/reports/show): a controller builds a
  # uniform @report and this renders it as the page, or as a spreadsheet
  # with the same columns. Shared by Reports and by Courses' own reports.
  #
  # Every report looks and works the same way (Tim, 2026-12-12): one bar of
  # switches with the section's other reports (the Report switch), the pink
  # Period select, and the report's own pink dropdowns; headline figures;
  # the table, whose last row is the period's total; and Print and Download
  # spreadsheet. Who opens a report, and which are listed, is ReportCatalog.
  #
  # A cell is a value, or { text:, path: } for one that opens something.
  module ReportPage
    extend ActiveSupport::Concern
    include TicketingPeriods

    # How a report by date adds its rows up, in the words of its switch.
    GRAINS = { "day" => "By day", "week" => "By week", "month" => "By month" }.freeze

    private

    def report_catalog
      @report_catalog ||= ReportCatalog.new(Current.user, Current.organization)
    end

    # A report this person can't read goes back to the reports they can.
    def ensure_report_readable(key)
      return if report_catalog.readable?(key)

      back = report_catalog.opens? ? manage_reports_path : manage_path
      redirect_to back, notice: "That report isn't open to you. One of your organization's managers can give you access."
    end

    # Column descriptor: label + value format (:text, :number, :currency).
    def col(label, format = :text)
      { label: label, format: format }
    end

    # The periods every report offers, in one order: this month, the last 12
    # months, all time (where the report can count everything), this
    # calendar year and the last one ("ticket sales for this year, per
    # show", asked 2026-12-22), then each of the last 12 months and 4
    # quarters. `default` is a period's key, or nil for this month.
    def report_period(default: nil, all_time: true)
      chosen_period
      year = { key: "last-12-months", label: "Last 12 months", from: Date.current.beginning_of_month << 11, to: Date.current.end_of_month }
      all = { key: "all", label: "All time", from: nil, to: nil }
      calendar_years = [ Date.current.year, Date.current.year - 1 ].map do |number|
        { key: number.to_s, label: number.to_s, from: Date.new(number, 1, 1), to: Date.new(number, 12, 31) }
      end
      @periods = [ @periods.first, year, (all if all_time), *calendar_years, *@periods.drop(1) ].compact
      @period = @periods.find { |period| period[:key] == params[:period].presence } ||
                @periods.find { |period| period[:key] == default } || @periods.first
    end

    def report_grain(default)
      GRAINS.key?(params[:grain]) ? params[:grain] : default
    end

    def grain_dropdown(grain)
      { label: "Add up", name: "grain", selected: grain, options: GRAINS.map { |value, words| { value: value, text: words } } }
    end

    # The switches bar: the period, the report's own dropdowns, and its
    # charts (the shared line chart). `keep` is every choice, carried on each
    # link and on the spreadsheet.
    def report_switches(keep: {}, dropdowns: [], charts: [], empty: nil)
      { period: @period, periods: @periods, params: { period: @period[:key] }.merge(keep).compact,
        dropdowns: dropdowns, charts: charts, empty: empty }
    end

    # Each day, week, or month from the first day to the last, as [ first
    # day, last day ]: a week from Sunday, as everywhere here, and a week or
    # month that crosses the ends cut to them.
    def date_buckets(first, last, grain)
      return [] if first.nil? || last.nil?

      (first..last).group_by { |day| bucket_start(day, grain, first) }.map { |start, days| [ start, days.last ] }
    end

    def bucket_start(day, grain, first)
      start = case grain
      when "week" then day.beginning_of_week
      when "month" then day.beginning_of_month
      else day
      end
      [ start, first ].max
    end

    # A row's first cell on a report by date, in full words: a day, the
    # days of a week, or a month, with the year when it isn't this year.
    def date_label(from, to, grain)
      year = from.year == Date.current.year && to.year == Date.current.year ? "" : ", %Y"
      case grain
      when "month" then from.strftime("%B %Y")
      when "week"
        if from == to then from.strftime("%A, %B %-d#{year}")
        elsif from.month == to.month then "#{from.strftime('%B %-d')} to #{to.strftime("%-d#{year}")}"
        else "#{from.strftime('%B %-d')} to #{to.strftime("%B %-d#{year}")}"
        end
      else from.strftime("%A, %B %-d#{year}")
      end
    end

    # Build the uniform report and respond as HTML (shared template) or CSV.
    #   switches  the period, the report's own dropdowns, and its charts
    #             (report_switches); the Report switch is added here, from
    #             the section's reports this person reads (ReportCatalog)
    #   breadcrumbs, links  for a report that lives outside Reports
    def render_report(key:, title:, subtitle:, columns:, rows:, total_row: nil, stats: [], switches: nil,
                      breadcrumbs: nil, links: [], csv_path: nil)
      kept = switches&.fetch(:params, {}) || {}
      if switches && ReportCatalog.report(key)
        family = report_catalog.family(key)
        if family.size > 1
          switches = switches.merge(reports: {
            selected: key,
            options: family.map { |report| { value: report[:key], text: report[:title], path: report_catalog.path_for(report[:key], period: @period[:key]) } }
          })
        end
      end
      @report = {
        key: key, title: title, subtitle: subtitle, stats: stats, columns: columns, rows: rows, total_row: total_row,
        switches: switches, breadcrumbs: breadcrumbs, links: links,
        filename: key.to_s.dasherize,
        csv_path: csv_path || report_catalog.path_for(key, format: :csv, **kept)
      }

      respond_to do |format|
        format.html { render "manage/reports/show" }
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
      value.is_a?(Hash) ? value[:text] : value
    end

    def format_currency(amount)
      "$#{ActiveSupport::NumberHelper.number_to_delimited(format('%.2f', amount.to_f))}"
    end
  end
end
