# frozen_string_literal: true

require "prawn"
require "prawn/table"

# A board packet (BoardPacket) as one PDF, letter size, a page for each
# page ticked.
class BoardPacketPdf
  include PdfHelpers

  def initialize(packet)
    @packet = packet
    @organization = packet.organization
  end

  def render
    Prawn::Fonts::AFM.hide_m17n_warning = true
    @pdf = Prawn::Document.new(page_size: "LETTER", margin: 54, info: { Title: winansi("#{@organization.name}: board packet, #{@packet.month_name}") })
    pages = @packet.pages
    if pages.empty?
      heading("Board packet", "No pages are ticked.")
    else
      pages.each_with_index do |page, index|
        @pdf.start_new_page if index.positive?
        heading(page.title, page.note)
        send(:"draw_#{page.key}")
      end
    end
    @pdf.number_pages "#{winansi(@organization.name)} · Board packet, #{@packet.month_name} · <page> of <total>", at: [ 0, -18 ], size: 8, color: "666666"
    @pdf.render
  end

  private

  def heading(title, note)
    @pdf.text winansi(@organization.name), size: 10, color: "666666"
    @pdf.text winansi("Board packet, #{@packet.month_name}"), size: 10, color: "666666"
    @pdf.move_down 10
    @pdf.text winansi(title), size: 16, style: :bold
    @pdf.text winansi(note), size: 10, color: "666666"
    rule(@pdf, gap: 8)
  end

  # A table with its first row as the heading, numbers to the right, and
  # the rows named in `bold` set heavier.
  def table(rows, bold: [], widths: nil)
    options = { width: @pdf.bounds.width, cell_style: { size: 9, borders: [], padding: [ 3, 4 ] } }
    options[:column_widths] = widths if widths
    @pdf.table(rows, **options) do |t|
      t.columns(1..-1).align = :right
      t.row(0).font_style = :bold
      t.row(0).borders = [ :bottom ]
      t.row(0).border_color = "cccccc"
      bold.each { |index| t.row(index).font_style = :bold }
    end
  end

  def nothing(words)
    @pdf.text winansi(words), size: 10, color: "666666"
  end

  def draw_activities
    data = @packet.activities
    rows = [ [ "", winansi(@packet.month.strftime("%B")), "Year so far" ] ]
    bold = []
    data[:sections].each do |title, lines|
      bold << rows.size
      rows << [ winansi(title), "", "" ]
      lines.each do |line|
        bold << rows.size if line.total
        rows << [ winansi(line.label), money(line.month_cents), money(line.year_cents) ]
      end
    end
    bold << rows.size
    rows << [ winansi(data[:bottom].label), money(data[:bottom].month_cents), money(data[:bottom].year_cents) ]
    table(rows, bold: bold)
    @pdf.move_down 8
    nothing("The year so far is from #{@packet.year.begin.strftime('%B %-d, %Y')}. Counted when it was earned.")
  end

  def draw_position
    statement = @packet.position
    rows = [ [ winansi(statement.subtitle), "" ] ]
    bold = []
    statement.sections.each do |section|
      bold << rows.size
      rows << [ winansi(section.title), "" ]
      section.lines.each { |line| rows << [ winansi(line.label), money(line.cents) ] }
      bold << rows.size
      rows << [ winansi(section.total_label), money(section.total_cents) ]
    end
    bold << rows.size
    rows << [ winansi(statement.bottom.label), money(statement.bottom.cents) ]
    table(rows, bold: bold)
  end

  def draw_funds
    funds = @packet.funds
    rows = [ [ "Fund", "Came in this year", "Spent this year", "Holds" ] ] +
           funds.map { |fund| [ winansi(fund.name), money(fund.in_cents), money(fund.out_cents), money(fund.balance_cents) ] }
    rows << [ "Total", money(funds.sum(&:in_cents)), money(funds.sum(&:out_cents)), money(funds.sum(&:balance_cents)) ]
    table(rows, bold: [ rows.size - 1 ])
  end

  def draw_tickets
    shows = @packet.shows
    return nothing("No show in #{@packet.month_name} sold tickets here.") if shows.empty?

    rows = [ [ "Show", "Tickets", "Revenue", "Seats filled" ] ] + shows.map do |show|
      [ winansi("#{show.title} · #{show.date.strftime('%a %b %-d, %-l:%M %p')}"), show.tickets.to_s, money(show.sales_cents),
        (show.filled_percent ? "#{show.filled_percent}% of #{show.seats}" : "No limit") ]
    end
    rows << [ "Total", shows.sum(&:tickets).to_s, money(shows.sum(&:sales_cents)), "" ]
    table(rows, bold: [ rows.size - 1 ], widths: { 1 => 60, 2 => 80, 3 => 90 })
    @pdf.move_down 8
    nothing("Revenue is the price of the tickets, before fees and tax. Seats filled counts tickets issued at no charge.")
  end

  def draw_donations
    summary = @packet.donations
    table([ [ "In #{winansi(@packet.month_name)}", "" ],
            [ "Donations", summary.count.to_s ],
            [ "Given", money(summary.given_cents) ],
            [ "Received, after fees", money(summary.received_cents) ] ])
    campaigns = @packet.campaigns
    return if campaigns.empty?

    @pdf.move_down 16
    rows = [ [ "Campaign", "Raised", "Goal", "" ] ] + campaigns.map do |campaign|
      [ winansi(campaign.name), money(campaign.raised_cents), (campaign.goal_cents ? money(campaign.goal_cents) : "No goal"), (campaign.percent ? "#{campaign.percent}%" : "") ]
    end
    table(rows)
  end

  def draw_cash
    rows = [ [ "As of #{winansi(@packet.month_end.strftime('%B %-d, %Y'))}", "" ] ] + @packet.cash.map { |row| [ winansi(row.name), money(row.cents) ] }
    rows << [ "Total", money(@packet.cash_total_cents) ]
    table(rows, bold: [ rows.size - 1 ])
  end
end
