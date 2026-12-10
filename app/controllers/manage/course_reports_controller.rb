# frozen_string_literal: true

module Manage
  # Courses' own sales reports (CourseSalesReport), on every plan: by date,
  # by course, and inside one course by run and by named price. Reports
  # lists the first two on Pro. They render through the shared report page,
  # so each prints and downloads as a spreadsheet like every other report.
  #
  # Sales are the course's price before tax and fees; Tax has its own
  # column and is never part of "You keep".
  class CourseReportsController < Manage::ManageController
    include TicketingPeriods
    include Manage::ReportPage

    # Sales figures are for owners, managers, and a role that opens Courses,
    # the same as every other course page; a viewer reads none of them.
    before_action :ensure_user_is_manager

    GRAINS = { "day" => "By day", "week" => "By week", "month" => "By month" }.freeze
    VIEWS = { "run" => "By run", "price" => "By price" }.freeze
    MONEY = %i[sales_cents tax_cents fee_cents refunded_cents keep_cents].freeze
    SUBTITLE = "Course sales are each course's price, before tax and fees. Tax has its own column and is never part of what you keep. " \
               "Fees are our fee and card processing that came out of your prices; what students paid on top is not counted."

    def by_date
      choose_period(default: "month")
      grain = GRAINS.key?(params[:grain]) ? params[:grain] : "day"
      one = courses.find_by(id: params[:production_id]) if params[:production_id].present?
      report = CourseSalesReport.new(Current.organization, from: @period[:from], to: @period[:to], production_ids: one ? [ one.id ] : courses.pluck(:id))
      dated = report.by_date(grain)
      kept = { period: @period[:key], grain: grain, production_id: one&.id }.compact
      render_report(
        key: :course_sales_by_date, title: "Course Sales by Date",
        subtitle: "Registrations and money for each day, week, or month, by the day each registration was paid for. #{SUBTITLE}",
        stats: stats(report.summary),
        columns: [ col(GRAINS.fetch(grain).delete_prefix("By ").capitalize), *money_columns ],
        rows: dated.select(&:any?).map { |row| [ date_label(row, grain), *figures(row) ] },
        total_row: [ @period[:label], *figures(report.summary) ],
        switches: {
          period: @period, periods: @periods, params: kept, empty: "No one registered in this period.",
          dropdowns: [
            { label: "Add up", name: "grain", selected: grain, options: GRAINS.map { |value, words| { value: value, text: words } } },
            *([ { label: "Course", name: "production_id", selected: one&.id.to_s,
                  options: [ { value: nil, text: "Every course" } ] + course_names.map { |name, id| { value: id, text: name } } } ] if course_names.size > 1)
          ],
          charts: [
            { title: "Registrations", data: dated.to_h { |row| [ row.from.iso8601, row.registrations ] }, label: "registrations", singular: "registration" },
            { title: "Course sales", data: dated.to_h { |row| [ row.from.iso8601, row.sales_cents / 100.0 ] }, label: "course sales", format: "money" }
          ]
        },
        breadcrumbs: [ [ "Courses", manage_course_offerings_path ] ],
        links: [ { text: "By course", path: manage_course_sales_by_course_path } ],
        csv_path: manage_course_sales_by_date_path(format: :csv, **kept)
      )
    end

    def by_course
      choose_period(default: "all")
      report = CourseSalesReport.new(Current.organization, from: @period[:from], to: @period[:to], production_ids: courses.pluck(:id))
      kept = { period: @period[:key] }
      rows = report.by_course.map do |row|
        [ { text: row.key.name, path: manage_course_sales_course_path(row.key, period: @period[:key]) }, *figures(row) ]
      end
      render_report(
        key: :course_sales_by_course, title: "Course Sales by Course",
        subtitle: "Each course's registrations and money. Open a course for its runs and its prices. #{SUBTITLE}",
        stats: stats(report.summary),
        columns: [ col("Course"), *money_columns ],
        rows: rows,
        total_row: [ @period[:label], *figures(report.summary) ],
        switches: { period: @period, periods: @periods, params: kept, dropdowns: [], charts: [] },
        breadcrumbs: [ [ "Courses", manage_course_offerings_path ] ],
        links: [ { text: "By date", path: manage_course_sales_by_date_path } ],
        csv_path: manage_course_sales_by_course_path(format: :csv, **kept)
      )
    end

    # One course: its runs, or its named prices.
    def course
      course = courses.find(params[:production_id])
      choose_period(default: "all")
      view = VIEWS.key?(params[:view]) ? params[:view] : "run"
      report = CourseSalesReport.new(Current.organization, from: @period[:from], to: @period[:to], production_ids: [ course.id ])
      kept = { period: @period[:key], view: view }
      if view == "price"
        first_column = col("Price")
        rows = report.by_price(course).map { |row| [ row.key, *figures(row) ] }
      else
        first_column = col("Run")
        rows = report.by_run(course).map { |row| [ { text: run_label(row.key), path: manage_course_offering_path(row.key) }, *figures(row) ] }
      end
      render_report(
        key: :course_sales_course, title: "#{course.name}: sales",
        subtitle: "#{course.name}'s registrations and money, run by run or by the price each person registered at. #{SUBTITLE}",
        stats: stats(report.summary),
        columns: [ first_column, *money_columns ],
        rows: rows,
        total_row: [ @period[:label], *figures(report.summary) ],
        switches: {
          period: @period, periods: @periods, params: kept, charts: [],
          dropdowns: [ { label: "Show", name: "view", selected: view, options: VIEWS.map { |value, words| { value: value, text: words } } } ]
        },
        breadcrumbs: [ [ "Courses", manage_course_offerings_path ], [ "Course Sales by Course", manage_course_sales_by_course_path(period: @period[:key]) ] ],
        csv_path: manage_course_sales_course_path(course, format: :csv, **kept)
      )
    end

    private

    # The courses this person can open, in this organization.
    def courses
      @courses ||= Current.user.accessible_productions.courses.where(organization_id: Current.organization.id)
    end

    def course_names
      @course_names ||= courses.order(:name).pluck(:name, :id)
    end

    # The months and quarters every sales report offers, with the last 12
    # months and all time ahead of them.
    def choose_period(default:)
      chosen_period
      year = { key: "last-12-months", label: "Last 12 months", from: Date.current.beginning_of_month << 11, to: Date.current.end_of_month }
      all = { key: "all", label: "All time", from: nil, to: nil }
      @periods = [ @periods.first, year, all, *@periods.drop(1) ]
      @period = @periods.find { |period| period[:key] == params[:period] } || (default == "all" ? all : @periods.first)
    end

    def money_columns
      [ col("Registrations", :number), col("Course sales", :currency), col("Tax", :currency), col("Fees", :currency),
        col("Refunded", :currency), col("You keep", :currency) ]
    end

    def figures(row)
      [ row.registrations, *MONEY.map { |name| row.public_send(name) / 100.0 } ]
    end

    def stats(summary)
      [
        { label: "Registrations", value: summary.registrations },
        { label: "Course sales", value: format_currency(summary.sales_cents / 100.0) },
        { label: "Refunded", value: format_currency(summary.refunded_cents / 100.0) },
        { label: "You keep", value: format_currency(summary.keep_cents / 100.0) }
      ]
    end

    # A run in a row: its title, and the day it starts when it has sessions.
    def run_label(run)
      first = CoursePrices.first_session(run)
      first ? "#{run.title}, starting #{first.strftime('%B %-d, %Y')}" : run.title
    end

    # A row's first cell, in full words: a day, the days of a week, or a month.
    def date_label(row, grain)
      year = row.from.year == Date.current.year && row.to.year == Date.current.year ? "" : ", %Y"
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
  end
end
