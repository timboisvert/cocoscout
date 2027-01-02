# frozen_string_literal: true

# What a batch of gift certificates did (the 1.7 plan, section 4): how many
# were used, what their holders spent beyond them, and who came back.
#
#   used         certificates that took something off a paid order
#   spent_cents  what those orders' buyers paid, beyond the certificates
#   came_back    people (by email) who used one and later placed another
#                paid order with no certificate from this batch
class TicketGiftCertificateBatchStats
  Stats = Data.define(:issued, :used, :spent_cents, :came_back, :value_used_cents, :tickets_used) do
    def still_out = issued - used
  end

  def self.for(batch) = for_many([ batch ]).fetch(batch.id)

  # { batch id => Stats }, in a few queries for a whole list.
  def self.for_many(batches)
    ids = batches.map(&:id)
    return {} if ids.empty?

    certificates = TicketGiftCertificate.where(ticket_gift_certificate_batch_id: ids).live.pluck(:id, :ticket_gift_certificate_batch_id).to_h
    redemptions = TicketGiftCertificateRedemption.where(ticket_gift_certificate_id: certificates.keys, status: %w[redeemed refunded])
                                                 .includes(:ticket_order).to_a.group_by { |r| certificates[r.ticket_gift_certificate_id] }
    batches.to_h do |batch|
      rows = redemptions.fetch(batch.id, [])
      net = rows.group_by(&:ticket_gift_certificate_id).transform_values do |list|
        [ list.sum { |r| r.status == "redeemed" ? r.amount_cents : -r.amount_cents }, list.sum { |r| r.status == "redeemed" ? r.tickets_count : -r.tickets_count } ]
      end
      used = net.select { |_, (cents, tickets)| cents.positive? || tickets.positive? }
      orders = rows.select { |r| r.status == "redeemed" && used.key?(r.ticket_gift_certificate_id) }.filter_map(&:ticket_order).uniq
      [ batch.id, Stats.new(issued: certificates.count { |_, batch_id| batch_id == batch.id }, used: used.size,
                            spent_cents: orders.sum { |o| [ o.total_cents - o.refunded_cents.to_i, 0 ].max },
                            came_back: came_back(orders), value_used_cents: used.values.sum(&:first), tickets_used: used.values.sum(&:last)) ]
    end
  end

  def self.came_back(orders)
    first_use = orders.select { |o| o.buyer_email.present? && o.paid_at }.group_by { |o| o.buyer_email.downcase }.transform_values { |list| list.map(&:paid_at).min }
    return 0 if first_use.empty?

    organization_id = orders.first.organization_id
    later = TicketOrder.where(organization_id: organization_id).where.not(id: orders.map(&:id)).where.not(paid_at: nil)
                       .where("LOWER(buyer_email) IN (?)", first_use.keys).where("total_cents > 0").pluck(Arel.sql("LOWER(buyer_email)"), :paid_at)
    later.select { |email, paid_at| paid_at > first_use[email] }.map(&:first).uniq.size
  end

  private_class_method :came_back
end
