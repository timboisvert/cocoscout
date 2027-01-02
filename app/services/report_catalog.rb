# frozen_string_literal: true

# Every report, under the section it reports on (Tim, 2026-12-12: "We want
# the report section to feel like it belongs to the pieces it's made of").
# Reports is made of the sections' own reports: Ticketing's ticket sales,
# Courses' course sales, Money's revenue and payouts, Contracts' money and
# dates, and the shows and casting. Each section is named and drawn as the
# side list names and draws it.
#
# Reports shows a section, and each report in it, only when
#
#   - the organization uses what the report reads: listings of its own for
#     the ticket reports, courses for the course reports, live contracts for
#     the contract reports, books set up for Books' statements, a show's
#     money worked out for Show Revenue, a payout worked out for Payouts
#     Summary, and so on. One EXISTS each, asked once
#     per page. A report with nothing to read isn't listed;
#   - this person can read it. Whoever can read a section's own pages reads
#     that section's reports, at the level those pages ask of a role (view in
#     a Pro section, manage in a free one: ManageController#
#     role_opens_this_page?), so a Box office role reads Ticketing's reports
#     and an Education manager reads Courses'. The Reports grant reads every
#     section's reports, except what is a section's own (`own: true`): the
#     buyers' contact details and the Sales tax page stay with Ticketing,
#     and Books' statements with Books.
#     Owners, managers, and superadmins read everything. Nobody else on the
#     team reads any (Pro sections are the managers': PaidFeatureGate).
#
# This is the one list: the Reports page, each report's "Report" switch, the
# side list's Reports link, and the reports' own access all come from it.
class ReportCatalog
  # key, title, description, path (a route helper) and params (fixed ones
  # for it), module (the OrganizationAccess section whose readers read it,
  # when not the section's own), uses (what it reads, when not the section's
  # own), own (the Reports grant doesn't read it), page (another section's
  # own page, listed here and opened there: no Report switch).
  SECTIONS = [
    {
      key: :ticketing, name: "Ticketing", icon: "ticketing", module: "ticketing", uses: :ticket_listings,
      reports: [
        { key: :ticket_sales_by_show, title: "Ticket Sales by Show", path: :manage_report_ticket_sales_by_show_path,
          description: "Tickets, sales, products, refunds, and what you keep, per show." },
        { key: :ticket_sales_by_date, title: "Ticket Sales by Date", path: :manage_report_ticket_sales_by_date_path,
          description: "Tickets and money by day, week, or month, by the day sold or the day of the show." },
        { key: :ticket_sales_by_type, title: "Ticket Sales by Type", path: :manage_report_ticket_sales_by_type_path,
          description: "How each ticket type sold across a period." },
        { key: :ticket_sales_by_channel, title: "Ticket Sales by Channel", path: :manage_report_ticket_sales_by_channel_path,
          description: "Where the orders came from: online, your website, your tools, sales at the door, comps, passes, and group sales." },
        { key: :ticket_buyers, title: "Ticket Buyers", path: :manage_report_ticket_buyers_path, own: true,
          description: "Everyone who bought tickets in a period, with their contact details." },
        # Ticketing's own, like the buyers list: it has each donor's email.
        { key: :donations, title: "Donations", path: :manage_report_donations_path, own: true, uses: :donations, module: "donations",
          description: "Every donation in a period: who gave, what for, online or at the door, and what you received." },
        { key: :gift_certificates, title: "Gift Certificates", path: :manage_report_gift_certificates_path, uses: :gift_certificates,
          description: "Gift certificates issued, used, and still out, by batch." },
        # Ticketing's own page, where tax is set aside and marked paid, not a
        # report page: it has no Report switch.
        { key: :ticket_taxes, title: "Sales Tax", path: :manage_ticket_taxes_path, own: true, page: true,
          description: "Tax collected on tickets and courses, what's set aside, and marking it paid." }
      ]
    },
    {
      key: :courses, name: "Courses", icon: "courses", module: "courses", uses: :courses,
      reports: [
        { key: :course_sales_by_date, title: "Course Sales by Date", path: :manage_course_sales_by_date_path,
          description: "Registrations and money by day, week, or month." },
        { key: :course_sales_by_course, title: "Course Sales by Course", path: :manage_course_sales_by_course_path,
          description: "Each course's registrations and money, then its runs and its prices." }
      ]
    },
    {
      key: :money, name: "Money", icon: "money",
      reports: [
        # Books' own statements and year summary (Tim, 2026-12-12: "Yes, list
        # them"): listed here, never copied, so there is one profit and loss.
        # They open in Books, where their entries, accounts, and period lock
        # are, for whoever reads Books.
        { key: :books_profit_and_loss, title: "Profit and Loss", path: :manage_money_statements_path, params: { kind: "pnl" },
          module: "books", uses: :books, own: true, page: true,
          description: "From your books: what came in, what went out, and what's left, for any month, quarter, or year." },
        { key: :books_balance_sheet, title: "Balance Sheet", path: :manage_money_statements_path, params: { kind: "balance" },
          module: "books", uses: :books, own: true, page: true,
          description: "From your books: what you have, what you owe, and what's yours, on any day." },
        { key: :books_cash_flow, title: "Cash Flow", path: :manage_money_statements_path, params: { kind: "cash" },
          module: "books", uses: :books, own: true, page: true,
          description: "From your books: the cash that came in and went out, and where it went." },
        { key: :books_year_summary, title: "Year Summary", path: :manage_money_tax_year_path,
          module: "books", uses: :books, own: true, page: true,
          description: "From your books: the year's receipts and expenses as your tax return asks for them, with sales tax, forms, and fees." },
        # What each show's financials record, not the books: named so nobody
        # takes them for the profit and loss.
        { key: :revenue_by_production, title: "Show Revenue by Production", path: :manage_report_revenue_by_production_path,
          module: "settle_up", uses: :show_financials, description: "Each production's ticket and other revenue, as its shows' financials record it." },
        { key: :revenue_over_time, title: "Show Revenue by Date", path: :manage_report_revenue_over_time_path,
          module: "settle_up", uses: :show_financials, description: "Show revenue by day, week, or month, by the day of each show." },
        { key: :payouts_summary, title: "Payouts Summary", path: :manage_report_payouts_summary_path,
          module: "payouts", uses: :show_payouts, description: "What you've paid out and what's still owed." }
      ]
    },
    {
      key: :contracts, name: "Contracts", icon: "documents", module: "contracts", uses: :live_contracts,
      reports: [
        { key: :contract_money_by_date, title: "Contract Money by Date", path: :manage_report_contract_money_by_date_path,
          description: "Money in and out of your contracts by day, week, or month." },
        { key: :contract_money_by_contract, title: "Contract Money by Contract", path: :manage_report_contract_money_by_contract_path,
          description: "Each contract's dates and money, or each contractor's." },
        { key: :contract_payments, title: "Contract Payments", path: :manage_report_contract_payments_path,
          description: "Every contract payment due in a period, coming in or going out, and where it stands." },
        { key: :contract_dates_by_room, title: "Contract Dates by Room", path: :manage_report_contract_dates_by_room_path,
          description: "How many dates each room is booked for contracts, by kind of event." }
      ]
    },
    {
      key: :shows, name: "Shows & Events", icon: "shows", module: "shows", uses: :shows,
      reports: [
        { key: :events_summary, title: "Events Summary", path: :manage_report_events_summary_path,
          description: "Shows and events by type, and how many are upcoming, past, and canceled." }
      ]
    },
    {
      key: :casting, name: "Casting", icon: "casting", module: "casting", uses: :cast,
      reports: [
        { key: :cast_participation, title: "Cast Participation", path: :manage_report_cast_participation_path,
          description: "How many shows each performer is in." }
      ]
    }
  ].freeze

  # Every report by its key, with its section's module and use filled in.
  REPORTS = SECTIONS.flat_map do |section|
    section[:reports].map do |report|
      { module: section[:module], uses: section[:uses] }.merge(report).merge(section: section[:key])
    end
  end.index_by { |report| report[:key] }.freeze

  def self.report(key) = REPORTS[key.to_sym]

  def initialize(user, organization)
    @user = user
    @organization = organization
    @levels = {}
    @uses = {}
  end

  # The sections this organization uses that this person reads, each with
  # its reports: [{ key:, name:, icon:, reports: [...] }].
  def sections
    @sections ||= SECTIONS.filter_map do |section|
      reports = section[:reports].map { |report| REPORTS.fetch(report[:key]) }.select { |report| listed?(report) }
      section.except(:reports, :module, :uses).merge(reports: reports) if reports.any?
    end
  end

  # Listed: the organization uses what it reads, and this person reads it.
  def listed?(report)
    report = REPORTS.fetch(report) unless report.is_a?(Hash)
    uses?(report[:uses]) && readable?(report[:key])
  end

  # Can this person open the report, whatever the organization uses?
  def readable?(key)
    report = REPORTS[key.to_sym]
    return false if report.nil? || @user.nil? || @organization.nil?
    return true if everything?
    return false unless OrganizationAccess.governed?(@user, @organization)

    reads_section?(report[:module]) || (!report[:own] && reads_section?("reports"))
  end

  # Does this person read any report at all? The Reports page and its side
  # list link open for them.
  def opens?
    REPORTS.each_key.any? { |key| readable?(key) }
  end

  # The other report pages of the same section this person can open, the
  # one asked about included, in order: a report's Report switch. Pages
  # that aren't reports (Sales tax) aren't in it.
  def family(key)
    report = REPORTS.fetch(key.to_sym)
    REPORTS.values.select { |other| other[:section] == report[:section] && !other[:page] && (other[:key] == report[:key] || listed?(other)) }
  end

  def path_for(key, **params)
    report = REPORTS.fetch(key.to_sym)
    Rails.application.routes.url_helpers.public_send(report[:path], **report.fetch(:params, {}), **params)
  end

  private

  def everything?
    @user.superadmin? || @organization.manageable_by?(@user)
  end

  # The level a section's own pages ask of a role: view in a Pro section,
  # where reading is reading, and manage in a free one, whose pages are open
  # to every viewer and keep their numbers for who runs the section.
  def reads_section?(section)
    needed = OrganizationAccess::FREE_MODULES.include?(section) ? "manage" : "view"
    level = (@levels[section] ||= OrganizationAccess.level(@user, @organization, section))
    OrganizationAccess::LEVEL_RANK[level] >= OrganizationAccess::LEVEL_RANK[needed]
  end

  def uses?(what)
    return @uses[what] if @uses.key?(what)

    org = @organization
    shows = Show.joins(:production).where(productions: { organization_id: org.id })
    @uses[what] = case what
    when :ticket_listings then org.ticket_listings.exists?
    when :donations then org.ticket_donations.was_given.exists?
    when :gift_certificates then org.ticket_gift_certificates.promotional.exists?
    # Books starts when its categories are set up (BooksCategoriesGate).
    when :books then org.books_categories_set_up_at.present?
    when :courses then org.productions.courses.exists?
    when :show_financials then ShowFinancials.where(show_id: shows.select(:id)).exists?
    when :show_payouts then ShowPayout.where(show_id: shows.select(:id)).exists?
    when :live_contracts then org.contracts.where(status: %w[active completed]).exists?
    when :shows then shows.exists?
    when :cast then ShowPersonRoleAssignment.where(show_id: shows.select(:id)).where.not(assignable_id: nil).exists?
    else false
    end
  end
end
