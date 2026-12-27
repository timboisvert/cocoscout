# frozen_string_literal: true

require "csv"

module Tax
  # The year's 1099-NECs as a spreadsheet, with everything needed to file each
  # one: full tax ID numbers, the payer's and the person's details, and every
  # box we fill in. Its columns are named after the form's own boxes, for
  # someone typing them into a filing service's website or the IRS's (IRIS).
  # It is not the IRS's upload template, which is only handed out inside IRIS
  # to someone who has the IRS's code for it.
  class FilingExport
    HEADERS = [
      "Form", "Tax year", "Corrected",
      "Payer name", "Payer EIN", "Payer address line 1", "Payer address line 2", "Payer city", "Payer state", "Payer ZIP", "Payer phone",
      "Recipient name", "Recipient business name", "Recipient tax ID type", "Recipient tax ID",
      "Recipient address line 1", "Recipient address line 2", "Recipient city", "Recipient state", "Recipient ZIP",
      "Box 1a: Nonemployee compensation", "Box 1b: Cash tips (included in 1a)", "Box 1c: Tipped occupation codes (TTOC)",
      "Box 4: Federal income tax withheld", "Account number"
    ].freeze

    def initialize(forms)
      @forms = forms
    end

    def to_csv
      CSV.generate do |csv|
        csv << HEADERS
        @forms.each { |form| csv << row_for(form) }
      end
    end

    def filename(tax_year)
      "1099-NEC #{tax_year} to file #{Time.zone.now.strftime('%Y-%m-%d')}.csv"
    end

    private

    def row_for(form)
      [
        "1099-NEC", form.tax_year, form.corrects_id.present? ? "Yes" : "No",
        form.payer_name, form.payer_ein,
        form.payer_address_line1, form.payer_address_line2, form.payer_city, form.payer_state, form.payer_zip, form.payer_phone,
        form.recipient_name, form.recipient_business_name, form.recipient_tin_type.to_s.upcase, form.w9_submission&.tin.to_s,
        form.recipient_address_line1, form.recipient_address_line2, form.recipient_city, form.recipient_state, form.recipient_zip,
        dollars(form.reported_box1_cents), dollars(form.reported_tips_cents), form.reported_tip_codes.join(", "),
        dollars(form.federal_withheld_cents), form.id
      ]
    end

    def dollars(cents)
      format("%.2f", cents.to_i / 100.0)
    end
  end
end
