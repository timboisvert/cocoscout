# frozen_string_literal: true

require "prawn"
require "prawn/table"

# A year-end letter to a donor as a PDF, letter size: one donor's, or
# several one after another, each on a page of its own (the ones with no
# email address, to print).
class DonationLetterPdf
  include PdfHelpers

  def initialize(organization, year, donors)
    @organization = organization
    @year = year
    @donors = donors.is_a?(Array) ? donors : [ donors ]
    @status = organization.nonprofit_status
  end

  def render
    Prawn::Fonts::AFM.hide_m17n_warning = true
    pdf = Prawn::Document.new(page_size: "LETTER", margin: 72, info: { Title: winansi("#{@status.legal_name}: #{@year} donations") })
    @donors.each_with_index do |donor, index|
      pdf.start_new_page unless index.zero?
      letter(pdf, donor)
    end
    pdf.render
  end

  private

  def letter(pdf, donor)
    pdf.text winansi(@status.legal_name), size: 14, style: :bold
    pdf.text winansi(Time.current.in_time_zone(@organization.time_zone.presence || "UTC").strftime("%B %-d, %Y")), size: 10, color: "666666"
    pdf.move_down 24
    pdf.text winansi("Dear #{donor.first_name || 'friend'},"), size: 11
    pdf.move_down 10
    pdf.text winansi(@status.letter_message(@year)), size: 11, leading: 3
    pdf.move_down 14
    rows = donor.lines.map { |line| [ winansi(line.label), (line.stated ? money(line.cents) : "No value stated") ] }
    rows << [ "Total", money(donor.total_cents) ] if donor.stated?
    pdf.table(rows, width: pdf.bounds.width, cell_style: { size: 10, borders: [ :bottom ], border_color: "dddddd", padding: [ 6, 4 ] }) do |t|
      t.columns(1).align = :right
      next unless donor.stated?

      t.row(-1).font_style = :bold
      t.row(-1).borders = []
    end
    pdf.move_down 14
    if (sentence = @status.letter_sentence)
      pdf.text winansi(sentence), size: 10, leading: 3
      pdf.move_down 14
    end
    pdf.text "With thanks,", size: 11
    pdf.text winansi(@status.signer_words || @organization.name), size: 11
  end
end
