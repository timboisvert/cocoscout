# frozen_string_literal: true

# Gift certificates issued, used, and still out, by batch (the 1.7 plan,
# section 4; in ReportCatalog under Ticketing). By the day each was issued.
# A row per batch (an apology's certificates are a batch too), then one row
# each for those issued one at a time, member perks, and donors' thank-yous.
# A voided certificate isn't counted; an expired one that was never used is
# its own column, since it is no longer out.
class GiftCertificatesReport
  Row = Data.define(:name, :batch, :worth, :issued, :used, :expired, :still_out, :taken_off_cents)
  LOOSE = { "issued" => "Issued one at a time", "membership" => "Member perks", "donation" => "Thank-yous for donors",
            "batch" => "Batches removed", "apology" => "Apologies" }.freeze

  def initialize(organization, from: nil, to: nil)
    @organization = organization
    @from = from
    @to = to
  end

  def rows
    @rows ||= begin
      certificates = scope.includes(:batch).to_a
      taken = TicketGiftCertificateRedemption.where(ticket_gift_certificate_id: certificates.map(&:id), status: %w[redeemed refunded])
                                             .group(:ticket_gift_certificate_id, :status).sum(:amount_cents)
      groups = certificates.group_by { |certificate| certificate.batch || certificate.origin }
      groups.sort_by { |key, list| [ key.is_a?(String) ? 1 : 0, -list.map(&:created_at).max.to_i ] }.map do |key, list|
        used = list.reject(&:untouched?)
        expired = list.select { |certificate| certificate.untouched? && certificate.expired? }
        Row.new(name: key.is_a?(String) ? LOOSE.fetch(key, key) : key.name, batch: (key unless key.is_a?(String)),
                worth: (key.each_words unless key.is_a?(String)), issued: list.size, used: used.size, expired: expired.size,
                still_out: list.count(&:usable?),
                taken_off_cents: list.sum { |c| taken.fetch([ c.id, "redeemed" ], 0) - taken.fetch([ c.id, "refunded" ], 0) })
      end
    end
  end

  def issued = rows.sum(&:issued)
  def used = rows.sum(&:used)
  def still_out = rows.sum(&:still_out)
  def taken_off_cents = rows.sum(&:taken_off_cents)

  private

  def scope
    certificates = @organization.ticket_gift_certificates.live.promotional
    return certificates unless @from

    zone = ActiveSupport::TimeZone[@organization.time_zone.to_s] || Time.zone
    certificates.where(created_at: zone.local(@from.year, @from.month, @from.day)..zone.local(@to.year, @to.month, @to.day).end_of_day)
  end
end
