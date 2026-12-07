# frozen_string_literal: true

# Tickets and money each email to followers brought in: paid orders whose
# checkout started from one of its links (utm "campaign" => "fe-<id>").
#
# A date sold by another organization under a contract is counted too
# (Newsletters, step 3): the email's button opens the seller's page for the
# date, marked the same way, and the order is the seller's. Only orders at
# the sender's own box office, or for a date one of the sender's own dates
# follows (Show#linked_show), are counted: a campaign typed onto some other
# organization's checkout counts nothing. The dollars are the show's ticket
# sales before any contract's split.
class FollowerEmailSales
  # { follower_email_id => { tickets:, cents: } }
  def self.for(organization, emails)
    keys = Array(emails).to_h { |email| [ email.campaign_key, email.id ] }
    return {} if keys.empty?

    campaign = Arel.sql("ticket_orders.utm ->> 'campaign'")
    orders = orders_for(organization).where("ticket_orders.utm ->> 'campaign' IN (?)", keys.keys)
    cents = orders.group(campaign).sum(:total_cents)
    tickets = Ticket.joins(:ticket_order).merge(orders).group(campaign).count
    keys.each_with_object({}) do |(key, id), result|
      next unless cents.key?(key)

      result[id] = { tickets: tickets[key].to_i, cents: cents[key].to_i }
    end
  end

  # Per date, for a sent email's page:
  # [{ show:, buyers:, tickets:, cents:, seller: }]. buyers: the different
  # addresses that bought. seller: the organization that sold them, when it
  # isn't the sender.
  def self.by_show(follower_email)
    organization = follower_email.organization
    orders = follower_email.ticket_orders.includes(ticket_listing: { show: { production: :organization } })
    tickets = Ticket.where(ticket_order_id: orders.select(:id)).group(:ticket_order_id).count
    orders.group_by { |order| order.ticket_listing&.show }.filter_map do |show, list|
      next unless show

      seller = show.production.organization
      { show: show, buyers: list.map { |order| order.buyer_email.to_s.strip.downcase }.uniq.size,
        tickets: list.sum { |order| tickets[order.id].to_i }, cents: list.sum(&:total_cents),
        seller: (seller unless seller.id == organization.id) }
    end.sort_by { |row| row[:show].date_and_time }
  end

  # Paid orders an email of this organization's can count: its own, and the
  # ones for dates its own dates follow.
  def self.orders_for(organization)
    followed = Show.joins(:production).where(productions: { organization_id: organization.id }).where.not(linked_show_id: nil).select(:linked_show_id)
    TicketOrder.where(status: "paid")
               .where("ticket_orders.organization_id = :id OR ticket_orders.ticket_listing_id IN (:listings)",
                      id: organization.id, listings: TicketListing.where(show_id: followed).select(:id))
  end
end
