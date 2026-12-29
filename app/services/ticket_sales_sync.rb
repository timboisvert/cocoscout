# frozen_string_literal: true

# Keeps a show's financials honest about what CocoScout sold: one "CocoScout
# Tickets" row on its ticket sales (Show Financials), counting paid tickets
# and their face value — never fees or tax. Contract settlements read the
# totals those rows add up to, so a revenue split settles off real sales with
# nobody typing them in.
#
# Products bought with the tickets (bottles) go where the theater said: a
# product that counts as ticket revenue joins the row's amount, so a split
# sees it; any other is a "CocoScout products" line in other revenue, so the
# show's net is right but no split ever touches it. The same lines with a
# site's name hold the products sold on that site (TicketOutsideSales).
#
# Donations given for the show (at its checkout or its door) are a
# "CocoScout donations" line in other revenue, what the organization keeps
# of them: in the show's net, never in a split (Tim, 2026-12-08).
class TicketSalesSync
  SOURCE_KEY = "cocoscout"
  SOURCE_NAME = "CocoScout Tickets"
  PRODUCTS_LABEL = "CocoScout products"
  DONATIONS_LABEL = "CocoScout donations"
  # The other revenue lines Ticketing keeps up: never typed, never posted to
  # the books a second time (each sale and donation posts itself).
  KEPT_LABELS = [ PRODUCTS_LABEL, DONATIONS_LABEL ].freeze

  # Is this other revenue line one Ticketing keeps up?
  def self.kept?(item) = item.is_a?(Hash) && KEPT_LABELS.include?(item["description"])

  # What a show's kept line comes to, in cents.
  def self.kept_cents(financials, label)
    return 0 unless financials

    financials.normalized_other_revenue_details.select { |i| i.is_a?(Hash) && i["description"] == label }.sum { |i| (i["amount"].to_f * 100).round }
  end

  def self.source_for(organization)
    organization.ticket_sources.find_by(system_key: SOURCE_KEY) ||
      organization.ticket_sources.create!(name: SOURCE_NAME, system_key: SOURCE_KEY, position: -1)
  rescue ActiveRecord::RecordInvalid, ActiveRecord::RecordNotUnique
    # A source the org named "CocoScout Tickets" itself becomes the built-in one.
    source = organization.ticket_sources.find_by!(name: SOURCE_NAME)
    source.update!(system_key: SOURCE_KEY)
    source
  end

  # The tickets the CocoScout line counts: sold here for money.
  def self.paid_tickets(listing)
    Ticket.joins(:ticket_order)
          .where(ticket_listing_id: listing.id, status: Ticket::SOLD_STATUSES)
          .where(ticket_orders: { money_path: %w[cocoscout cash] })
          .where("tickets.price_cents > tickets.discount_cents")
  end

  # Those tickets by ticket type, in the types' order: [[ "General Admission", 11 ], ...].
  def self.by_type(listing)
    paid_tickets(listing).joins(:ticket_tier).group("ticket_tiers.position", "ticket_tiers.id", "ticket_tiers.name").count
                         .sort_by { |(position, id, _), _| [ position.to_i, id ] }.map { |(_, _, name), count| [ name, count ] }
  end

  def self.sync!(show)
    listing = show.ticket_listing
    return unless listing

    paid = paid_tickets(listing)
    count = paid.count
    included_tax = TaxLine.where(taxable_type: "Ticket", taxable_id: paid.select(:id), included: true).sum(:tax_cents)
    face_cents = paid.sum("tickets.price_cents - tickets.discount_cents") - included_tax
    # An upgrade's difference the organization collected itself (cash, its
    # own card reader) is ticket money too (TicketOrderExchange).
    # One paid by card on an invoice counts the same (TicketUpgrades).
    upgraded = TicketExchange.where(to_order_id: listing.ticket_orders.where(status: %w[paid partially_refunded]).select(:id))
    face_cents += upgraded.sum(:collected_cents) + upgraded.where(settled: "invoice").sum(:upgrade_cents)

    # The donation part of a benefit ticket is a donation, in Books and
    # here: in the show's net, never in a split (BenefitTickets).
    benefit_cents = BenefitTickets.sync!(listing)
    face_cents -= benefit_cents

    counted, other = product_face_cents(listing)

    source = source_for(show.production.organization)
    financials = show.show_financials || show.create_show_financials!(revenue_type: "ticket_sales")
    line = financials.ticket_sales_lines.find_or_initialize_by(ticket_source: source)
    if count.zero? && counted.zero?
      line.destroy! if line.persisted?
    else
      line.update!(tickets_sold: count, amount: (face_cents + counted) / 100.0)
    end
    sync_other_revenue!(financials, other)
    sync_other_revenue!(financials, donation_cents(listing) + benefit_cents, DONATIONS_LABEL)
    # A contract settling off this show's sales (a revenue share, a minus-fee
    # deal) follows every sale, refund and exchange, not just worksheet saves.
    ContractPaymentSyncService.new(show).call unless Show.skip_contract_payment_sync?
  end

  # Face value of the products sold for this show (no fees, no tax), split
  # into what counts as ticket revenue and what doesn't.
  # A product added from the show's page and paid in cash at the door counts
  # here too, whatever its order; one paid on another site is that site's
  # (TicketOutsideSales.sync_source!).
  def self.product_face_cents(listing)
    sold = TicketOrderItem.joins(:ticket_order).where(ticket_listing_id: listing.id, status: TicketOrderItem::SOLD_STATUSES)
    items = sold.where(paid_on: nil, ticket_orders: { money_path: %w[cocoscout cash] }).or(sold.where(paid_on: "cash"))
    included_tax = TaxLine.where(taxable_type: "TicketOrderItem", taxable_id: items.select(:id), included: true)
                          .joins("JOIN ticket_order_items ON ticket_order_items.id = tax_lines.taxable_id")
                          .group("ticket_order_items.counts_toward_ticket_revenue").sum(:tax_cents)
    face = items.group(:counts_toward_ticket_revenue).sum("unit_price_cents * quantity")
    [ face.fetch(true, 0) - included_tax.fetch(true, 0), face.fetch(false, 0) - included_tax.fetch(false, 0) ]
  end

  # What the organization keeps of the donations given for this show.
  def self.donation_cents(listing) = TicketDonation.given.where(ticket_listing_id: listing.id).sum(:org_net_cents)

  # The one "CocoScout products" entry among the show's other revenue, kept
  # in step; the theater's own entries are left alone.
  def self.sync_other_revenue!(financials, cents, label = PRODUCTS_LABEL)
    details = financials.normalized_other_revenue_details.reject { |item| item.is_a?(Hash) && item["description"] == label }
    details << { "description" => label, "amount" => cents / 100.0 } if cents.positive?
    return if details == financials.normalized_other_revenue_details

    financials.update_columns(other_revenue_details: details, updated_at: Time.current)
  end
end
