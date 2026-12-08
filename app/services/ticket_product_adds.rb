# frozen_string_literal: true

# A product added from a show's page to someone's order, paid for outside it
# (Tim, 2026-12-08: "we sell a product on Ticket Tailor with tickets, and we
# have a way to log the ticket sales but not the bottle, so we end up
# forgetting about it on show time").
#
#   add!     puts the line on one of the show's orders, paid in cash at the
#            door or on another site; or, for a buyer from another site with
#            no order here, makes a "Paid elsewhere" order holding just the
#            product, under their name. Either way it's on the guest list
#            and the door's To deliver list like any bottle.
#   remove!  takes back a line added by mistake.
#
# No money moves through CocoScout: the line never joins the order's totals
# or its refunds (TicketOrderItem#paid_on). Its amount reaches the show's
# financials where it was paid: cash with CocoScout's own lines
# (TicketSalesSync), another site with that site's (TicketOutsideSales).
class TicketProductAdds
  class Error < StandardError; end

  MAX_QUANTITY = 50

  # What can be added: the production's products at its prices, then the
  # organization's others at their standard price (a production that sells
  # the bottle only on another site never set it up here).
  def self.offers(listing)
    own = listing.production_ticketing&.product_offers || []
    others = listing.organization.ticket_products.active.ordered.where.not(id: own.map(&:id)).map do |product|
      TicketProductOffer.new(product: product, price_cents: product.price_cents,
                             counts_toward_ticket_revenue: product.counts_toward_ticket_revenue, taxable: product.taxable)
    end
    own + others
  end

  # order: one of the show's paid orders, or nil for a buyer from another site
  # (buyer_name, and paid_on "elsewhere"). source: the site, for "elsewhere".
  # amount_cents: what they paid for all of them; nil means the offer's price.
  def self.add!(listing:, product_id:, quantity:, paid_on:, by:, order: nil, source: nil, amount_cents: nil, buyer_name: nil, buyer_email: nil)
    raise Error, "This show was canceled." if listing.status == "canceled" || listing.show.canceled

    offer = offers(listing).find { |o| o.id == product_id.to_i } or raise Error, "Choose a product."
    quantity = quantity.to_i
    raise Error, "Enter how many, from 1 to #{MAX_QUANTITY}." unless quantity.between?(1, MAX_QUANTITY)
    raise Error, "Choose how it was paid for." unless TicketOrderItem::PAID_ON.include?(paid_on)
    raise Error, "Choose the site they bought it on." if paid_on == "elsewhere" && source.nil?
    if order.nil?
      raise Error, "Enter the buyer's name." if buyer_name.to_s.squish.blank?
      raise Error, "Someone with no order here bought it on another site." unless paid_on == "elsewhere"
    end
    total = amount_cents.nil? ? offer.price_cents * quantity : amount_cents.to_i
    raise Error, "Enter what they paid." if total.negative?

    item = nil
    ActiveRecord::Base.transaction do
      order ||= TicketOrder.create!(organization: listing.organization, ticket_listing: listing, status: "paid", paid_at: Time.current,
                                    channel: "elsewhere", money_path: "external", fee_mode: listing.effective_fee_mode,
                                    buyer_name: buyer_name.to_s.squish, buyer_email: buyer_email.to_s.strip.downcase.presence)
      item = order.ticket_order_items.create!(organization_id: order.organization_id, ticket_listing: listing, ticket_product: offer.product,
                                              status: "valid", name: offer.name, description: offer.description,
                                              unit_price_cents: (total.to_f / quantity).round, quantity: quantity,
                                              counts_toward_ticket_revenue: offer.counts_toward_ticket_revenue,
                                              paid_on: paid_on, ticket_source: (source if paid_on == "elsewhere"), added_by: by)
      resync!(listing, item)
    end
    item
  end

  # A line added by mistake: void, and a "Paid elsewhere" order that held
  # nothing else goes with it.
  def self.remove!(item)
    raise Error, "Only a product added from the show's page can be removed here." unless item.paid_outside? && item.sold?

    ActiveRecord::Base.transaction do
      item.update!(status: "void")
      order = item.ticket_order
      if order.channel == "elsewhere" && order.api_key_id.nil? && order.tickets.none? && !order.ticket_order_items.sold.exists?
        order.update!(status: "canceled", canceled_at: Time.current)
      end
      resync!(item.ticket_listing, item)
    end
  end

  def self.resync!(listing, item)
    if item.paid_on == "elsewhere"
      TicketOutsideSales.sync_source!(listing, item.ticket_source)
      ContractPaymentSyncService.new(listing.show).call unless Show.skip_contract_payment_sync?
    else
      TicketSalesSync.sync!(listing.show)
    end
  end
end
