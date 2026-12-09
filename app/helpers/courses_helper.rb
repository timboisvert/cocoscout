# frozen_string_literal: true

# The public course page, in the storefront's words and numbers.
module CoursesHelper
  # What one registration costs, all in: the course, its tax, and the fees a
  # student pays on top, adding up to the price shown (CoursePricing's own
  # math). One row means nothing to break down.
  def course_price_breakdown(offering, price_cents = offering.current_price_cents)
    quote = CoursePricing.quote(offering, price_cents)
    rows = [ [ "Course", quote.base_cents ] ]
    rows << [ quote.tax.label, quote.tax_cents ] if quote.tax_cents.positive?
    rows << [ "Fees", quote.buyer_fee_cents ] if quote.buyer_pays?
    TicketingHelper::PriceBreakdown.new(rows: rows, total_cents: quote.total_cents)
  end

  # "incl. sales tax 8% & fees", or nil when the price is the whole price.
  def course_price_note(offering)
    quote = CoursePricing.quote(offering)
    parts = [ (quote.tax.label.downcase if quote.tax_cents.positive?), ("fees" if quote.buyer_pays?) ].compact
    parts.any? ? "incl. #{parts.join(' & ')}" : nil
  end

  # The lines a registration was paid in: the course, then its tax and the
  # fees paid on top (muted).
  def course_registration_lines(registration)
    lines = [ [ "Course fee", registration.amount_cents, false ] ]
    lines << [ CourseTax.quote(registration.course_offering).label, registration.tax_cents, true ] if registration.tax_cents.to_i.positive?
    lines << [ "Fees", registration.buyer_fee_cents, true ] if registration.buyer_fee_cents.to_i.positive?
    lines
  end

  # The data a pricing form carries so its fee box (fee-calculator) works out
  # a registration the way CoursePricing will: who pays the fees, and the
  # organization's tax on courses.
  def course_fee_calculator_data(organization, fee_mode)
    tax = TicketTaxSetting.current(organization, kind: "courses")
    { controller: "fee-calculator", fee_calculator_fee_mode_value: fee_mode,
      fee_calculator_tax_bps_value: tax.set? ? TicketTaxSetting.to_bps(tax.percent) : 0,
      fee_calculator_tax_mode_value: tax.mode.presence || "added" }
  end

  # "Sales tax 10.25%", for the fee box's tax row.
  def course_tax_label(organization)
    tax = TicketTaxSetting.current(organization, kind: "courses")
    tax.set? ? "#{tax.name.presence || 'Tax'} #{format('%g', tax.percent.to_d)}%" : nil
  end

  # "7:00 – 9:00 PM" / "11:30 AM – 1:00 PM" / "7:00 PM".
  def course_session_time(show)
    starts = show.date_and_time
    return starts.strftime("%-l:%M %p") unless show.duration_minutes.present?

    ends = starts + show.duration_minutes.minutes
    if starts.strftime("%p") == ends.strftime("%p")
      "#{starts.strftime('%-l:%M')} – #{ends.strftime('%-l:%M %p')}"
    else
      "#{starts.strftime('%-l:%M %p')} – #{ends.strftime('%-l:%M %p')}"
    end
  end
end
