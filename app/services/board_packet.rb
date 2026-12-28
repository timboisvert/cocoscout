# frozen_string_literal: true

# A nonprofit's board packet (1.6): one PDF with the pages a board reads
# each month, from what is already in Books and the box office. The
# organization ticks the pages once and the choice is kept for next month
# (nonprofit_profiles.board_packet_pages). It is emailed to the people with
# the Board member role (OrganizationAccess).
#
#   packet = BoardPacket.new(organization, Date.new(2026, 11, 1))
#   BoardPacketPdf.new(packet).render
class BoardPacket
  Page = Data.define(:key, :title, :note)
  KEYS = %w[activities position funds tickets donations cash].freeze
  MONTHS_BACK = 12

  ActivityRow = Data.define(:label, :month_cents, :year_cents, :total)
  FundRow = Data.define(:name, :in_cents, :out_cents, :balance_cents)
  ShowRow = Data.define(:title, :date, :tickets, :sales_cents, :seats, :filled_percent)
  CampaignRow = Data.define(:name, :raised_cents, :goal_cents, :percent)
  CashRow = Data.define(:name, :cents)

  attr_reader :organization, :month

  def initialize(organization, month = nil, pages: nil)
    @organization = organization
    @month = (month || self.class.default_month).beginning_of_month
    @keys = pages
  end

  # The month a board meets about: the last one that is over.
  def self.default_month = Date.current.prev_month.beginning_of_month

  # The months to choose from: this one and the twelve before it, back to
  # the organization's first.
  def self.months(organization)
    first = organization.created_at.to_date.beginning_of_month
    (0..MONTHS_BACK).map { |back| Date.current.beginning_of_month << back }.select { |month| month >= first }.presence || [ Date.current.beginning_of_month ]
  end

  def self.month_from(organization, value)
    month = (Date.strptime(value.to_s, "%Y-%m") rescue nil)
    months(organization).include?(month) ? month : (months(organization).include?(default_month) ? default_month : months(organization).first)
  end

  # The pages ticked, kept from the last time; all six until then.
  def self.chosen(organization)
    kept = organization.nonprofit_profile&.board_packet_pages
    kept.nil? ? KEYS : KEYS & Array(kept)
  end

  def self.choose!(organization, keys)
    profile = organization.nonprofit_profile or return
    profile.update!(board_packet_pages: KEYS & Array(keys).map(&:to_s))
  end

  # Who it is emailed to: everyone on the team with the Board member role.
  def self.board(organization)
    organization.organization_roles.where(company_role: "viewer").where("access_roles @> ?", [ "board_member" ].to_json)
                .includes(:user).filter_map(&:user).select { |user| user.email_address.present? }
  end

  def month_end = [ month.end_of_month, Date.current ].min
  def month_name = month.strftime("%B %Y")
  def over? = month.end_of_month < Date.current
  def year = @year ||= organization.nonprofit_status.year_containing(month_end)
  def keys = @keys ||= self.class.chosen(organization)
  def filename = "#{organization.name.parameterize}-board-packet-#{month.strftime('%Y-%m')}.pdf"

  # Every page there is, with the words under its name, for the list of ticks.
  def all_pages
    [
      Page.new("activities", statements.words[:pnl], "#{month.strftime('%B')}, and the year so far"),
      Page.new("position", "Statement of financial position", "As of #{month_end.strftime('%B %-d')}"),
      Page.new("funds", "Money by fund", "What came in and what was spent from each"),
      Page.new("tickets", "Ticket sales by show", "Tickets, revenue, and seats filled"),
      Page.new("donations", "Donations and campaigns", "Donations in the month, and each campaign against its goal"),
      Page.new("cash", "Cash", "Your bank accounts and your CocoScout balance")
    ]
  end

  def pages = all_pages.select { |page| keys.include?(page.key) }

  # --- What each page holds ---------------------------------------------------

  # [[section title, [ActivityRow...]], ...] and the bottom line: the month
  # beside the year so far.
  def activities
    @activities ||= begin
      in_month = statements.profit_and_loss(span(month, month_end))
      in_year = statements.profit_and_loss(span(year.begin, month_end))
      sections = in_year.sections.each_with_index.map do |section, index|
        of_month = in_month.sections[index]
        by_label = of_month.lines.to_h { |line| [ line.label, line.cents ] }
        rows = section.lines.map { |line| ActivityRow.new(line.label, by_label[line.label].to_i, line.cents, false) }
        [ section.title, rows + [ ActivityRow.new(section.total_label, of_month.total_cents, section.total_cents, true) ] ]
      end
      { sections: sections, bottom: ActivityRow.new(in_year.bottom.label, in_month.bottom.cents, in_year.bottom.cents, true) }
    end
  end

  def position = @position ||= statements.balance_sheet(month_end)

  def funds
    @funds ||= FundBalances.new(organization, as_of: month_end).rows.map { |row| FundRow.new(row.name, row.in_cents, row.out_cents, row.balance_cents) }
  end

  # The month's shows, by the day of each, with what other sites sold.
  def shows
    @shows ||= TicketSalesReport.new(organization, from: month, to: month_end, basis: "event").by_show.map do |row|
      seats = Ticketing::Inventory.new(row.listing).capacity
      held = row.tickets + row.outside + row.comps
      ShowRow.new(row.listing.display_title, row.listing.show.date_and_time, row.tickets + row.outside, row.gross_cents + row.outside_cents,
                  seats, (seats.to_i.positive? ? (held * 100.0 / seats).round : nil))
    end
  end

  def donations = @donations ||= DonationsReport.new(organization, from: month, to: month_end, days: true).summary

  # Every campaign that ran in the month, against its goal.
  def campaigns
    @campaigns ||= organization.donation_campaigns.order(:created_at).select do |campaign|
      started = campaign.starts_on || campaign.created_at.to_date
      ended = campaign.ended_at&.to_date || campaign.ends_on
      started <= month_end && (ended.nil? || ended >= month)
    end.map { |campaign| CampaignRow.new(campaign.name, campaign.raised_cents, campaign.goal_cents, campaign.percent) }
  end

  def cash
    @cash ||= begin
      accounts = organization.ledger_accounts.active.where(key: BooksStatements::CASH_ACCOUNTS).order(:code).to_a
      sums = BooksBalances.sums(organization, to: month_end, account_ids: accounts.map(&:id))
      accounts.map { |account| CashRow.new(account.name, sums[account.id].to_i) }
    end
  end

  def cash_total_cents = cash.sum(&:cents)

  private

  def statements = @statements ||= BooksStatements.new(organization)
  def span(from, to) = from.in_time_zone.beginning_of_day..to.in_time_zone.end_of_day
end
