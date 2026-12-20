# frozen_string_literal: true

module Manage
  # Courses' own sales reports (CourseSalesReport), on every plan: by date,
  # by course, and inside one course by run and by named price. Reports
  # lists the first two on Pro, in its Courses section (ReportCatalog). They
  # render through the shared report page, so each looks, prints, and
  # downloads as a spreadsheet like every other report.
  #
  # Sales are the course's price before tax and fees; Tax has its own
  # column and is never part of "You keep".
  class CourseReportsController < Manage::ManageController
    include Manage::ReportPage

    # Sales figures are for owners, managers, a role that manages Courses
    # (as every other course page asks), and the Reports grant; a viewer
    # reads none of them (ReportCatalog).
    before_action -> { ensure_report_readable(action_name == "by_date" ? :course_sales_by_date : :course_sales_by_course) }

    VIEWS = { "run" => "By run", "price" => "By price" }.freeze
    MONEY = %i[sales_cents tax_cents fee_cents refunded_cents keep_cents].freeze
    SUBTITLE = "Course sales are each course's price, before tax and fees. Tax has its own column and is never part of what you keep. " \
               "Fees are our fee and card processing that came out of your prices; what students paid on top is not counted."

    def by_date
      report_period(default: nil)
      grain = report_grain("day")
      one = courses.find_by(id: params[:production_id]) if params[:production_id].present?
      report = CourseSalesReport.new(Current.organization, from: @period[:from], to: @period[:to], production_ids: one ? [ one.id ] : courses.pluck(:id))
      dated = report.by_date(grain)
      kept = { grain: grain, production_id: one&.id }
      render_report(
        key: :course_sales_by_date, title: "Course Sales by Date",
        subtitle: "Registrations and money for each day, week, or month, by the day each registration was paid for. #{SUBTITLE}",
        stats: stats(report.summary),
        columns: [ col(GRAINS.fetch(grain).delete_prefix("By ").capitalize), *money_columns ],
        rows: dated.select(&:any?).map { |row| [ date_label(row.from, row.to, grain), *figures(row) ] },
        total_row: [ @period[:label], *figures(report.summary) ],
        switches: report_switches(
          keep: kept, empty: "No one registered in this period.",
          dropdowns: [
            grain_dropdown(grain),
            *([ { label: "Course", name: "production_id", selected: one&.id.to_s,
                  options: [ { value: nil, text: "Every course" } ] + course_names.map { |name, id| { value: id, text: name } } } ] if course_names.size > 1)
          ],
          charts: [
            { title: "Registrations", data: dated.to_h { |row| [ row.from.iso8601, row.registrations ] }, label: "registrations", singular: "registration" },
            { title: "Course sales", data: dated.to_h { |row| [ row.from.iso8601, row.sales_cents / 100.0 ] }, label: "course sales", format: "money" }
          ]
        ),
        breadcrumbs: course_breadcrumbs
      )
    end

    def by_course
      report_period(default: "all")
      report = CourseSalesReport.new(Current.organization, from: @period[:from], to: @period[:to], production_ids: courses.pluck(:id))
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
        switches: report_switches,
        breadcrumbs: course_breadcrumbs
      )
    end

    # One course: its runs, or its named prices.
    def course
      course = courses.find(params[:production_id])
      report_period(default: "all")
      view = VIEWS.key?(params[:view]) ? params[:view] : "run"
      report = CourseSalesReport.new(Current.organization, from: @period[:from], to: @period[:to], production_ids: [ course.id ])
      if view == "price"
        first_column = col("Price")
        spread = report.pwyc_spread(course)
        money = ->(cents) { helpers.number_to_currency(cents / 100.0) }
        rows = report.by_price(course).map do |row|
          # Pay what you can says what students paid: the average, and the
          # least, the most, and the middle amount.
          key = row.key
          if row.key == TicketTier::PWYC_NAME && row.registrations.positive?
            key = "#{row.key}, average #{money.(row.sales_cents / row.registrations.to_f)}"
            key += " (least #{money.(spread[:least_cents])}, most #{money.(spread[:most_cents])}, middle #{money.(spread[:median_cents])})" if spread
          end
          [ key, *figures(row) ]
        end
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
        switches: report_switches(
          keep: { view: view },
          dropdowns: [ { label: "Show", name: "view", selected: view, options: VIEWS.map { |value, words| { value: value, text: words } } } ]
        ),
        breadcrumbs: course_breadcrumbs + [ [ "Course Sales by Course", manage_course_sales_by_course_path(period: @period[:key]) ] ],
        csv_path: manage_course_sales_course_path(course, format: :csv, period: @period[:key], view: view)
      )
    end

    private

    # The organization's courses, archived ones too: their sales are still
    # sales. Only its owners, managers, and roles read these reports.
    def courses
      @courses ||= Current.organization.productions.courses
    end

    # The reports live in Courses: back to Courses for whoever opens it, and
    # to Reports for the Reports grant, who may not.
    def course_breadcrumbs
      if OrganizationAccess.allows?(Current.user, Current.organization, :courses, :view)
        [ [ "Courses", manage_course_offerings_path ] ]
      else
        [ [ "Reports", manage_reports_path ] ]
      end
    end

    def course_names
      @course_names ||= courses.order(:name).pluck(:name, :id)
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
  end
end
