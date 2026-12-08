# frozen_string_literal: true

# Tickets sold on other sites, as the theater types them on a show's page:
# per site and ticket type, a count (and the money, when they have it).
#
#   record!       saves one show's rows for the sites in the form, then feeds
#                 each site's Show Financials line from them, so settlement
#                 already has the numbers. A site cleared to nothing loses
#                 its row and its line.
#   fed_source_ids the sites whose financials line comes from here, which
#                 the worksheet shows but doesn't let anyone type over.
class TicketOutsideSales
  # The ticket types another site gets a line for (Tim, 2026-11-04: a show
  # with "Reserve a spot" online and "Reserve a spot" at the door, at the
  # door's price, listed it twice for every site). A type sold only at our
  # door that shares its name with one sold online is that same ticket at
  # the door's price, which no other site sells, so it gets no line; unless
  # numbers were already saved against it, which stay in sight.
  def self.tiers_for(listing)
    tiers = listing.ticket_tiers.active.reject(&:bundle?)
    online = tiers.select(&:sells_online?).map { |tier| tier.name.to_s.downcase }
    saved = listing.ticket_outside_sales.pluck(:ticket_tier_id)
    tiers.reject { |tier| !tier.sells_online? && online.include?(tier.name.to_s.downcase) && saved.exclude?(tier.id) }
  end

  # Types the show no longer sells that still hold numbers typed for another
  # site (Tim, 2026-12-08: a date's type was replaced, the 4 on Ticket Tailor
  # saved on the old one were out of sight, and 7 typed on the new one made
  # 11). They stay in the window, named as no longer sold, so the numbers
  # can be seen and changed; one with nothing saved has no line.
  def self.retired_tiers_for(listing)
    listing.ticket_tiers.where.not(archived_at: nil).where(id: listing.ticket_outside_sales.select(:ticket_tier_id)).reject(&:bundle?)
  end

  # rows: { source_id => { tier_id => { "tickets" => "6", "amount" => "$120" } } }.
  # A site in the form is the whole truth for that site: a type it leaves out
  # sold nothing there. Sites not in the form are left alone. A type no
  # longer sold changes only when the form names it, so numbers saved on one
  # are never cleared by a form that couldn't show them.
  def self.record!(listing, rows)
    organization = listing.organization
    tiers = listing.ticket_tiers.active.reject(&:bundle?).index_by(&:id)
    retired = retired_tiers_for(listing).index_by(&:id)
    sources = organization.ticket_sources.hand_made.active.where(id: rows.keys).index_by(&:id)
    ActiveRecord::Base.transaction do
      rows.each do |source_id, by_tier|
        source = sources[source_id.to_i] or next
        (tiers.values + retired.values).each do |tier|
          next if retired.key?(tier.id) && !by_tier.to_h.key?(tier.id.to_s)

          cells = by_tier.to_h.fetch(tier.id.to_s, {})
          tickets = cells["tickets"].to_i
          cents = dollars_to_cents(cells["amount"])
          row = listing.ticket_outside_sales.find_or_initialize_by(ticket_tier: tier, ticket_source: source)
          if tickets.zero? && cents.zero?
            row.destroy! if row.persisted?
          else
            row.update!(organization: organization, tickets_sold: tickets, amount_cents: cents)
          end
        end
        sync_source!(listing, source)
      end
    end
    # A contract settling off this show's sales (a revenue share, a minus-fee
    # deal) follows what sold elsewhere too, as it does every CocoScout sale
    # (TicketSalesSync); before, it waited for a worksheet save.
    ContractPaymentSyncService.new(listing.show).call unless Show.skip_contract_payment_sync?
  end

  # A site's Show Financials row is what it sold here, every type added up:
  # the row the worksheet would show, fed from the show's page instead.
  # Products sold on the site (a bottle added from the show's page,
  # TicketProductAdds) go where the product says, as CocoScout's do
  # (TicketSalesSync): into the row's amount when they count as ticket
  # revenue, otherwise a "Ticket Tailor products" line in other revenue.
  def self.sync_source!(listing, source)
    rows = listing.ticket_outside_sales.where(ticket_source: source)
    products = product_cents(listing, source)
    financials = listing.show.show_financials || listing.show.create_show_financials!(revenue_type: "ticket_sales")
    line = financials.ticket_sales_lines.find_or_initialize_by(ticket_source: source)
    if rows.none? && products.fetch(true, 0).zero?
      line.destroy! if line.persisted?
    else
      line.update!(tickets_sold: rows.sum(:tickets_sold), amount: (rows.sum(:amount_cents) + products.fetch(true, 0)) / 100.0)
    end
    label = "#{source.name} products"
    before = financials.normalized_other_revenue_details
    TicketSalesSync.sync_other_revenue!(financials, products.fetch(false, 0), label)
    # That line is money that arrived elsewhere, so the books count it
    # (BooksOutsidePoster); the CocoScout one is written the same quiet way
    # but posts from its own ledger.
    ShowFinancials.post_to_books_after_commit(financials.id) if financials.reload.normalized_other_revenue_details != before
  end

  # What a site's products took for this show: { counts as ticket revenue => cents }.
  def self.product_cents(listing, source)
    TicketOrderItem.sold.where(ticket_listing_id: listing.id, paid_on: "elsewhere", ticket_source_id: source.id)
                   .group(:counts_toward_ticket_revenue).sum("unit_price_cents * quantity")
  end

  def self.fed_source_ids(show)
    listing_id = show.ticket_listing&.id
    return [] unless listing_id

    TicketOutsideSale.where(ticket_listing_id: listing_id).distinct.pluck(:ticket_source_id) |
      TicketOrderItem.sold.where(ticket_listing_id: listing_id, paid_on: "elsewhere").distinct.pluck(:ticket_source_id)
  end

  def self.dollars_to_cents(text)
    cleaned = text.to_s.delete("$,").strip
    cleaned.empty? ? 0 : (BigDecimal(cleaned) * 100).round.to_i
  rescue ArgumentError
    0
  end
end
