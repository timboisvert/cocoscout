# frozen_string_literal: true

# What one course registration costs, priced like a ticket order of one
# (Tim, 2026-12-09: "every registration in a course is a ticket. That's it.
# Fifty cent fee"; "If it's free ... it's free"): the price, its tax
# (CourseTax), our fee, and card processing at cost on the whole
# charge (TicketPricing.quote, the same math a ticket uses).
#
# Our fee goes by the plan (Tim, 2026-12-21: "$1 on producer, 50 cents on
# pro ... Free stays free"): on Producer nothing else pays for sending the
# organization its money, so a registration there carries $1.00. The student
# pays the two fees on top, or the organization absorbs them
# (CourseOffering#effective_fee_mode). A $0 course costs nothing.
#
# A registration stores the quote it was held at (attributes), and the rest
# of the course money reads those columns, never a rate.
class CoursePricing
  FEE_MODES = TicketingProfile::FEE_MODES
  PRO_FEE_CENTS = TicketPricing::PLATFORM_FEE_CENTS
  PRODUCER_FEE_CENTS = 100

  # Our fee on one paid registration, for this organization's plan today.
  def self.fee_cents(organization)
    organization&.on_paid_plan? ? PRO_FEE_CENTS : PRODUCER_FEE_CENTS
  end

  # The fee in words, after "our", as a sentence says it (docs/copy_rules.md):
  # "50 cents" or "$1".
  def self.fee_words(organization)
    cents = fee_cents(organization)
    return "#{cents} cents" if cents < 100

    (cents % 100).zero? ? "$#{cents / 100}" : format("$%.2f", cents / 100.0)
  end

  Quote = Data.define(:tax, :fee_mode, :base_cents, :tax_cents, :platform_fee_cents, :processing_cents,
                      :buyer_fee_cents, :total_cents, :org_net_cents) do
    # What the organization gives up out of the price and its tax: both fees
    # when it absorbs them, nothing when the student pays them on top.
    def org_fee_cents = base_cents + tax_cents - org_net_cents

    def fees? = platform_fee_cents.positive? || processing_cents.positive?
    def buyer_pays? = buyer_fee_cents.positive?

    # The columns a registration keeps.
    def attributes
      { amount_cents: base_cents, tax_cents: tax_cents, fee_mode: (fee_mode if fees?), platform_fee_cents: platform_fee_cents,
        processing_cents: processing_cents, buyer_fee_cents: buyer_fee_cents, cocoscout_fee_cents: org_fee_cents }
    end
  end

  # The fee columns for a payment that was charged with nothing on top (the
  # hosted checkout pages from before 2026): the organization absorbs them.
  def self.absorbed_attributes(base_cents:, tax_cents:)
    priced = TicketPricing.quote(items: [ { price_cents: base_cents, discount_cents: 0, tax_cents: tax_cents } ], fee_mode: "org")
    { fee_mode: ("org" if priced.platform_fee_cents.positive?), platform_fee_cents: priced.platform_fee_cents,
      processing_cents: priced.processing_cents, buyer_fee_cents: 0, cocoscout_fee_cents: base_cents + tax_cents - priced.org_net_cents }
  end

  def self.quote(offering, price_cents = offering.current_price_cents, fee_mode: offering.effective_fee_mode, tax_mode: nil)
    priced(CourseTax.quote(offering, price_cents, mode: tax_mode), fee_mode, offering.production.organization)
  end

  # Pay what you can (Tim, 2026-12-19): the amount a student chooses reads
  # as the course's prices read. All in, it holds the fees and the tax, so
  # the organization absorbs the fees unless the student covers them; shown
  # before taxes and fees, both go on top as for a fixed price.
  def self.pwyc_fee_mode(offering, covered: false)
    return offering.effective_fee_mode if offering.production.organization.course_prices_before_extras?

    covered ? "buyer" : "org"
  end

  def self.pwyc_tax_mode(offering)
    offering.production.organization.course_prices_before_extras? ? nil : "included"
  end

  def self.pwyc_quote(offering, amount_cents, covered: false)
    quote(offering, amount_cents, fee_mode: pwyc_fee_mode(offering, covered: covered), tax_mode: pwyc_tax_mode(offering))
  end

  # A price under the organization's own settings, before there is a course
  # to ask (the set-up steps, Courses settings).
  def self.preview(organization, price_cents, fee_mode: organization.course_fee_mode)
    priced(CourseTax.quote_for_organization(organization, price_cents), fee_mode, organization)
  end

  def self.priced(tax, fee_mode, organization)
    priced = TicketPricing.quote(
      # An item's price holds tax that is inside it; tax_cents is tax added on top.
      items: [ { price_cents: tax.mode == "included" ? tax.base_cents + tax.tax_cents : tax.base_cents, discount_cents: 0,
                 tax_cents: tax.mode == "included" ? 0 : tax.tax_cents } ],
      fee_mode: fee_mode, platform_fee_cents: fee_cents(organization)
    )
    Quote.new(tax: tax, fee_mode: fee_mode, base_cents: tax.base_cents, tax_cents: tax.tax_cents,
              platform_fee_cents: priced.platform_fee_cents, processing_cents: priced.processing_cents,
              buyer_fee_cents: priced.buyer_fee_cents, total_cents: priced.total_cents, org_net_cents: priced.org_net_cents)
  end
  private_class_method :priced
end
