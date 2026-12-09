# frozen_string_literal: true

require "csv"

module Manage
  # The one report page (views/manage/reports/show): a controller builds a
  # uniform @report and this renders it as the page, or as a spreadsheet
  # with the same columns. Shared by Reports and by Courses' own reports.
  #
  # A cell is a value, or { text:, path: } for one that opens something.
  module ReportPage
    extend ActiveSupport::Concern

    private

    # Column descriptor: label + value format (:text, :number, :currency).
    def col(label, format = :text)
      { label: label, format: format }
    end

    # Build the uniform report and respond as HTML (shared template) or CSV.
    #   filters   the period and basis selects of the older ticket reports
    #   chart     Ticket Sales by Date's switches and charts
    #   switches  a report's own Period select, dropdowns, and charts
    #             ({ period:, periods:, params:, dropdowns:, charts:, empty: })
    #   breadcrumbs, links  for a report that lives outside Reports
    def render_report(key:, title:, subtitle:, columns:, rows:, total_row: nil, stats: [], filters: nil, chart: nil,
                      switches: nil, breadcrumbs: nil, links: [], csv_path: nil)
      kept = (filters || chart || switches)&.fetch(:params, {}) || {}
      @report = {
        key: key, title: title, subtitle: subtitle, stats: stats, columns: columns, rows: rows, total_row: total_row,
        filters: filters, chart: chart, switches: switches, breadcrumbs: breadcrumbs, links: links,
        filename: key.to_s.dasherize,
        csv_path: csv_path || report_csv_path(key, kept)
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
