# frozen_string_literal: true

# Words and pills for Money → Taxes → 1099s and W-9s: where a person's W-9
# stands, where their 1099 stands, and what they were paid as.
module Tax1099sHelper
  TAX_PILL_COLORS = {
    green: "bg-green-100 text-green-700", amber: "bg-amber-100 text-amber-800", gray: "bg-gray-100 text-gray-700",
    pink: "bg-pink-100 text-pink-700", blue: "bg-blue-100 text-blue-700", red: "bg-red-50 text-red-700"
  }.freeze

  def tax_money(cents, precision: 2)
    cents.negative? ? "−#{number_to_currency(-cents / 100.0, precision: precision)}" : number_to_currency(cents / 100.0, precision: precision)
  end

  # "Staff pay $6,240.00 · Show pay $1,850.00"
  def tax_kind_breakdown(row)
    row.kind_cents.map { |kind, cents| "#{Tax::YearRoster::KINDS.dig(kind, :pay)} #{tax_money(cents)}" }.join(" · ")
  end

  # Where a person's W-9 stands: { text:, classes: }. tax_year decides one
  # line: the daily check requests W-9s only for the year we are in.
  def tax_w9_state(row, tax_year:)
    text, color =
      if row.w9?
        [ "W-9 on file", :green ]
      elsif row.w9_excused?
        [ "Marked as not needing a W-9", :gray ]
      elsif row.w9_requested_at
        reminded = row.w9_last_reminded_at && row.w9_last_reminded_at > row.w9_requested_at + 1.minute
        [ "W-9 requested #{row.w9_requested_at.strftime('%b %-d')}#{", reminded #{row.w9_last_reminded_at.strftime('%b %-d')}" if reminded}", :amber ]
      elsif !row.requestable?
        [ "No CocoScout account to request a W-9 through", (row.group == :needs ? :red : :gray) ]
      elsif row.staff_member.nil? && tax_year == Time.current.year && row.total_cents >= PerformerW9Requester::REQUEST_AT_CENTS
        [ "W-9 will be requested in the next daily check", (row.group == :needs ? :amber : :gray) ]
      else
        [ "W-9 not requested yet", (row.group == :needs ? :amber : :gray) ]
      end
    { text: text, classes: TAX_PILL_COLORS.fetch(color) }
  end

  # Where a 1099 stands: { text:, classes: }.
  def tax_form_stage(form)
    day = ->(time) { time&.strftime("%b %-d") }
    text, color =
      case form.stage
      when :waiting_on_w9 then [ "Waiting on a W-9", :amber ]
      when :to_review then [ "To review", :pink ]
      when :ready_to_send then [ "Reviewed, ready to send", :blue ]
      when :ready_to_mail then [ "Reviewed, mail on paper", :blue ]
      when :sent then [ [ "Sent", day.(form.delivered_at) ].compact.join(" "), :green ]
      when :mailed then [ [ "Mailed", day.(form.delivered_at) ].compact.join(" "), :green ]
      when :filed then [ [ "Filed", day.(form.filed_at) ].compact.join(" "), :green ]
      when :corrected then [ "Corrected", :amber ]
      else [ "Void", :gray ]
      end
    { text: text, classes: TAX_PILL_COLORS.fetch(color) }
  end
end
