# frozen_string_literal: true

# The Pay what you can part of a ticket checkout (Tim, 2026-12-19): where
# it stands, for the page and for Pay. Nothing is ever chosen for the buyer.
#
# The amount is usually chosen on the ticket page, with the count. A buyer
# who arrives without one (a checkout link from the API or the MCP tools, a
# waitlist offer) chooses it here first. The amount reads the way every
# price on the page reads: on an all-in page it is what the buyer pays for
# a ticket, tax and our fees inside it, and when the organization passes
# fees on the buyer can choose to cover them (two buttons, neither chosen);
# on a "+ taxes & fees" page it is the ticket's own price, and tax and fees
# are added as for any ticket.
class PayWhatYouCanCheckout
  attr_reader :order

  def initialize(order)
    @order = order
  end

  # The fee switch an order starts with: on an all-in page the fees are
  # inside the amount until the buyer covers them; otherwise the date's own.
  def self.fee_mode_for(listing, _channel)
    listing.prices_before_extras? ? listing.effective_fee_mode : "org"
  end

  # The tax on a Pay what you can ticket: inside the amount on an all-in
  # page, or in cash when cash holds it inside; otherwise the type's rule.
  def self.tax_mode(listing, order)
    return cash_tax_mode(listing, in_all: false) if order.money_path == "cash"

    listing.prices_before_extras? ? nil : "included"
  end

  # Cash at the door. in_all: the person working the door entered what the
  # buyer paid in all, so the tax is inside it. An amount for each ticket
  # reads as the page's prices read: all in, the tax is inside it; on a
  # "+ taxes & fees" page it follows the cash setting.
  def self.cash_tax_mode(listing, in_all:)
    return "included" if in_all || !listing.prices_before_extras?

    listing.cash_tax_mode
  end

  def listing = order.ticket_listing

  def tickets
    @tickets ||= order.tickets.includes(:ticket_tier).select { |ticket| ticket.ticket_tier.pay_what_you_can? }
  end

  # The order holds Pay what you can tickets.
  def offered? = tickets.any?

  def options = @options ||= PricingOptions.for(listing)

  def count = tickets.size
  def amount_cents = order.pwyc_amount_cents
  def chosen? = !amount_cents.nil?

  # The two fee buttons: online, all in, fees passed on, a paid amount.
  def fees_asked?
    offered? && chosen? && amount_cents.positive? && !order.channel.to_s.start_with?("door_") &&
      order.money_path == "cocoscout" && !listing.prices_before_extras? && listing.effective_fee_mode == "buyer"
  end

  # :choose (no amount yet), :fees (an amount, the fee question open), :ready.
  def state
    return :choose unless chosen?
    return :fees if fees_asked? && order.pwyc_cover_fees.nil?

    :ready
  end

  # The order's total each way, for the two buttons.
  def choices
    items = TicketCheckout.order_items(order)
    { plain: TicketPricing.quote(items: items, fee_mode: "org").total_cents,
      covered: TicketPricing.quote(items: items, fee_mode: "buyer").total_cents }
  end

  # What still has to be chosen before paying, in the page's words; nil when nothing.
  def waiting_words
    return nil unless offered?
    return "Choose what you would like to pay for each ticket above." if state == :choose
    return "Choose one of the two buttons above." if state == :fees

    # Checked again when they pay (plan section 5): the way or the minimum
    # may have changed while the tickets were held.
    return "These tickets are no longer sold as Pay what you can. Please start again." unless tickets.all? { |ticket| ticket.ticket_tier.live? }
    return "The minimum is now #{ActiveSupport::NumberHelper.number_to_currency(options.minimum_cents / 100.0)} for each ticket. Please choose again." if amount_cents < options.minimum_cents && !order.channel.to_s.start_with?("door_")

    nil
  end
end
