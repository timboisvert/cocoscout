# frozen_string_literal: true

require "prawn"
require "prawn/table"

module Tax
  # Renders a TaxForm1099 as a Form 1099-NEC: Copy B, the recipient's, and
  # Copy C, the payer's own. The IRS accepts a copy it didn't print when it
  # follows Publication 1179 (Rev. 7-2026), sections 4.1.3, 4.4.2, and 4.5.2:
  # the year, form number, and form name together; the payer's name, address,
  # whole EIN, and a phone number to call; the boxes titled as the official
  # form titles them, box 4's in bold; the notice for Copy B; and the
  # official instructions to the recipient. It never says "substitute".
  # Boxes that don't apply to anyone CocoScout pays (1d, 2, 3, 5 to 7) are
  # left out. Copy A, the IRS's, is never one of these.
  class Form1099NecPdf
    include PdfHelpers

    NOTICE = "This is important tax information and is being furnished to the IRS. If you are required to file a return, " \
             "a negligence penalty or other sanction may be imposed on you if this income is taxable and the IRS determines " \
             "that it has not been reported."

    # The instructions printed on the official form (Rev. December 2026), for
    # the boxes shown here. { box => text }: a box that isn't on the form
    # leaves its paragraph out.
    INSTRUCTIONS = [
      [ nil, "You received this form instead of Form W-2 because the payer did not consider you an employee and did not withhold income tax or social security and Medicare taxes." ],
      [ nil, "If you believe you are an employee and cannot get the payer to correct this form, report the amount shown in box %<box1>s on the line for \"Wages, salaries, tips, etc.\" of Form 1040, 1040-SR, or 1040-NR. You must also complete Form 8919 and attach it to your return. For more information, see Pub. 1779, Independent Contractor or Employee." ],
      [ nil, "If you are not an employee but the amount in box %<box1>s is not self-employment (SE) income (for example, it is income from a sporadic activity or a hobby), report the amount shown in box %<box1>s on the \"Other income\" line (on Schedule 1 (Form 1040))." ],
      [ nil, "<b>Recipient's taxpayer identification number (TIN).</b> For your protection, this form may show only the last four digits of your TIN. However, the issuer has reported your complete TIN to the IRS." ],
      [ nil, "<b>Box %<box1>s.</b> Shows your total nonemployee compensation. If the amount in this box is SE income, report it on Schedule C or F (Form 1040) if a sole proprietor or on Form 1065 and Schedule K-1 (Form 1065) if a partnership, and the recipient/partner completes Schedule SE (Form 1040)." ],
      [ :tips, "<b>Box 1b.</b> Shows the total amount of cash tips. \"Cash tips\" include tips received in cash or charged. This amount has been included in the amount reported in box 1a. Use the amount in box 1b when determining the qualified tip deduction in Part II of Schedule 1-A (Form 1040)." ],
      [ :tips, "<b>Box 1c.</b> Shows up to two Treasury Tipped Occupation Code(s) (TTOC) for your tipped occupation(s). Use this code(s) in determining the deduction for qualified tips in Part II of Schedule 1-A (Form 1040). If the occupation code 000 is used, and no other code is included in box 1c, your cash tips are not qualified tips; do not use the amount reported in box 1b for the deduction for qualified tips." ],
      [ nil, "<b>Note:</b> If you are receiving payments on which no income, social security, and Medicare taxes are withheld, you should make estimated tax payments. See Form 1040-ES (or Form 1040-ES (NR)). Individuals must report these amounts as explained in these box 1 instructions. Corporations, fiduciaries, and partnerships must report these amounts on the appropriate lines of their tax returns." ],
      [ nil, "<b>Box 4.</b> Shows backup withholding. A payer must backup withhold on certain payments if you did not give your TIN to the payer. See Form W-9, Request for Taxpayer Identification Number and Certification, for information on backup withholding. Include this amount on your income tax return as tax withheld." ],
      [ nil, "<b>Future developments.</b> For the latest information about developments related to Form 1099-NEC and its instructions, such as legislation enacted after they were published, go to www.irs.gov/Form1099NEC." ]
    ].freeze

    def initialize(form, copy: :recipient)
      @form = form
      @copy = copy
    end

    def render
      Prawn::Fonts::AFM.hide_m17n_warning = true
      pdf = Prawn::Document.new(page_size: "LETTER", margin: 40,
                                info: { Title: "Form 1099-NEC #{@form.tax_year}, #{winansi(@form.recipient_name)}" })
      header(pdf)
      parties(pdf)
      amounts(pdf)
      footer(pdf)
      instructions(pdf) unless payer_copy?
      pdf.render
    end

    def filename
      copy_label = payer_copy? ? "Copy C" : "Copy B"
      "1099-NEC #{@form.tax_year} #{sanitize(@form.recipient_name)} #{copy_label}.pdf"
    end

    private

    def payer_copy?
      @copy == :payer
    end

    def header(pdf)
      if @form.corrects_id.present?
        pdf.text "CORRECTED", size: 11, style: :bold
        pdf.move_down 2
      end
      pdf.text "Form 1099-NEC", size: 18, style: :bold
      pdf.text "Nonemployee Compensation", size: 12, style: :bold
      pdf.text "For calendar year #{@form.tax_year}", size: 10
      pdf.move_down 2
      pdf.text "#{payer_copy? ? 'Copy C, For Payer' : 'Copy B, For Recipient'} · OMB No. 1545-0116", size: 9, color: "555555"
      rule(pdf)
    end

    def parties(pdf)
      payer_lines = [ @form.payer_name, *@form.payer_address_lines, @form.payer_phone.presence&.then { |phone| "Telephone: #{phone}" } ]
      recipient_lines = [ @form.recipient_name, @form.recipient_business_name.presence, *@form.recipient_address_lines ]

      pdf.table([
        [ "PAYER", "RECIPIENT" ],
        [ payer_lines, recipient_lines ].map { |lines| winansi(lines.compact.join("\n")) },
        [ "PAYER'S TIN\n#{winansi(@form.formatted_payer_ein)}", "RECIPIENT'S TIN\n#{winansi(recipient_tin)}" ],
        [ { content: "Account number\n#{@form.id}", colspan: 2 } ]
      ], width: pdf.bounds.width, column_widths: [ pdf.bounds.width / 2 ] * 2,
         cell_style: { size: 9, padding: [ 6, 8 ], border_color: "999999" }) do |t|
        t.row(0).font_style = :bold
        t.row(0).background_color = "f0f0f0"
      end
    end

    def amounts(pdf)
      pdf.move_down 14
      rows = [ [ "#{box1}  Nonemployee compensation", money(@form.reported_box1_cents) ] ]
      if tips?
        rows << [ "1b  Cash tips (included in box 1a)", money(@form.reported_tips_cents) ]
        rows << [ "1c  TTOC (Treasury Tipped Occupation Code)", @form.reported_tip_codes.map { |code| "#{code}, #{TippedOccupations.name_for(code)}" }.join("\n") ]
      end
      rows << [ "4  Federal income tax withheld", money(@form.federal_withheld_cents) ]
      pdf.table(rows, width: pdf.bounds.width, column_widths: { 0 => 300 },
                      cell_style: { size: 11, padding: [ 8, 10 ], border_color: "999999" }) do |t|
        t.column(0).background_color = "f7f7f7"
        t.column(1).align = :right
        t.row(-1).font_style = :bold
      end
      return if @form.adjustment_cents.zero? || !payer_copy?

      # The payer's own note, for the payer's own copy.
      pdf.move_down 6
      note = "Includes a #{money(@form.adjustment_cents)} adjustment for payments settled outside CocoScout"
      note += ": #{@form.adjustment_note}" if @form.adjustment_note.present?
      pdf.text winansi(note), size: 8, color: "555555"
    end

    def footer(pdf)
      pdf.move_down 12
      pdf.text NOTICE, size: 9, style: :bold unless payer_copy?
      if payer_copy? && @form.status == "filed"
        pdf.text winansi("Filed with the IRS on #{@form.filed_at.to_date.strftime('%B %-d, %Y')}#{@form.filing_reference.present? ? " (confirmation #{@form.filing_reference})" : ''}."), size: 8, color: "555555"
      end
    end

    def instructions(pdf)
      rule(pdf)
      pdf.text "Instructions for Recipient", size: 10, style: :bold
      INSTRUCTIONS.each do |only_with, text|
        next if only_with == :tips && !tips?

        pdf.move_down 3
        pdf.text format(text, box1: box1), size: 7.5, inline_format: true
      end
    end

    # The box was plain "1" until the 2026 form split it.
    def box1
      @form.reports_tips? ? "1a" : "1"
    end

    def tips?
      @form.reported_tips_cents.positive?
    end

    # The person's own copy hides all but the last four, the way the IRS
    # writes it. The payer already has the number, so its copy shows it all.
    def recipient_tin
      full = payer_copy? && @form.w9_submission&.formatted_tin.presence
      full || "#{@form.recipient_tin_type == 'ein' ? '**-***' : '***-**-'}#{@form.recipient_tin_last4}"
    end

    def sanitize(str)
      str.to_s.gsub(/[^\w\s-]/, "").squish.presence || "Recipient"
    end
  end
end
