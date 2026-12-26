# frozen_string_literal: true

# A year of donations, donor by donor (1.6, Nonprofits): who gave, what,
# and the letter each one gets when the year is over. A donor is an email
# address; a donation with a name and no address belongs to that name, and
# its letter is printed. There is no donor record of their own: the
# donations are the record.
#
# The year is the calendar's, whatever month the organization's own year
# starts in: the letter is for the donor's tax return.
#
#   year = DonorYear.new(organization, 2026)
#   year.donors            # most given first
#   year.find(key)         # one donor, by email or "name:greta lindqvist"
#   year.to_send           # donors who get a letter by email
#   year.to_print          # donors who get one and have no address
class DonorYear
  Line = Struct.new(:on, :words, :cents, :stated, keyword_init: true) do
    # "March 14 · General"
    def label = "#{on.strftime('%B %-d')} · #{words}"
  end

  Donor = Struct.new(:key, :name, :email, :donations, :lines, :letter, keyword_init: true) do
    def total_cents = lines.sum(&:cents)
    # Donations, and the orders whose benefit tickets were part donation.
    def count = lines.size
    # False for a donor who gave only goods or services: nothing to total.
    def stated? = lines.any?(&:stated)
    # Only grants: a grantor's paperwork is the grant's own, not a letter.
    def grants_only? = donations.any? && donations.size == lines.size && donations.all?(&:grant?)
    def letter? = !grants_only?
    def emailed? = letter? && email.present?
    def printed? = letter? && email.blank?
    def sent_at = letter&.sent_at
    def first_name = name.to_s.split.first.presence
    def display_name = name.presence || email

    # "3 donations", "2 donations, one by check", "1 grant: no letter".
    def what_words
      return "#{ActionController::Base.helpers.pluralize(count, 'grant')}: no letter" if grants_only?

      words = ActionController::Base.helpers.pluralize(count, "donation")
      checks = donations.count { |d| d.channel == "check" }
      at_checkout = donations.count { |d| d.channel == "checkout" } + (count - donations.size)
      words += " at checkout" if at_checkout == count && count > 1
      words += ", #{checks == 1 ? 'one' : checks} by check" if checks.positive? && checks < count
      words += ", by check" if checks == count && checks.positive?
      words += " · no email" if email.blank?
      words
    end
  end

  attr_reader :organization, :year

  # The year the page opens on: the one just ended through June, since
  # that is when its letters are sent; this one after that.
  def self.current_year(organization)
    today = Time.current.in_time_zone(organization.time_zone.presence || "UTC").to_date
    today.month <= 6 ? today.year - 1 : today.year
  end

  # The years anything was given in, newest first.
  def self.years(organization)
    zone = organization.time_zone.presence || "UTC"
    first, last = organization.ticket_donations.given.pick(Arel.sql("MIN(paid_at)"), Arel.sql("MAX(paid_at)"))
    return [] unless first

    (first.in_time_zone(zone).year..last.in_time_zone(zone).year).to_a.reverse
  end

  def initialize(organization, year)
    @organization = organization
    @year = year.to_i
  end

  def zone = @zone ||= ActiveSupport::TimeZone[organization.time_zone.presence || "UTC"] || Time.zone

  def range
    zone.local(year, 1, 1)...zone.local(year + 1, 1, 1)
  end

  def donations
    @donations ||= organization.ticket_donations.given.where(paid_at: range).order(:paid_at, :id)
                               .includes(:donation_campaign, :fund, :production, :ticket_listing).to_a
  end

  # Most given first, then by name. A donation with no name and no address
  # is nobody's, and is in the year's total alone.
  def donors
    @donors ||= begin
      letters = organization.donation_letters.where(year: year).index_by(&:donor_key)
      by_key = donations.group_by { |donation| self.class.key_for(donation) }.except(nil)
      benefits = benefit_orders.group_by { |order| order.buyer_email.to_s.strip.downcase }
      (by_key.keys | benefits.keys).map do |key|
        given = by_key[key] || []
        orders = benefits[key] || []
        name = given.reverse.find { |d| d.donor_name.present? }&.donor_name || orders.filter_map { |order| order.buyer_name.presence }.last
        lines = given.map { |donation| line_for(donation) } + orders.map { |order| benefit_line_for(order) }
        Donor.new(key: key, name: name, email: given.filter_map(&:donor_email).first || orders.first&.buyer_email, donations: given,
                  lines: lines.sort_by(&:on), letter: letters[key])
      end.sort_by { |donor| [ -donor.total_cents, donor.display_name.to_s.downcase ] }
    end
  end

  def find(key) = donors.find { |donor| donor.key == key.to_s }

  def to_send = donors.select(&:emailed?)
  def to_print = donors.select(&:printed?)
  def unsent = to_send.reject(&:sent_at)

  # Everything given in the year, whoever gave it.
  def total_cents = donations.sum(&:letter_cents) + benefit_orders.sum { |order| BenefitTickets.receipt(order).donation_cents }

  # Orders paid in the year whose benefit tickets were part donation
  # (BenefitTickets), each with a buyer's email address.
  def benefit_orders
    @benefit_orders ||= begin
      ids = Ticket.where(status: Ticket::SOLD_STATUSES).where.not(benefit_value_cents: nil).select(:ticket_order_id)
      organization.ticket_orders.where(id: ids, paid_at: range, money_path: %w[cocoscout cash]).where.not(buyer_email: [ nil, "" ])
                  .includes(ticket_listing: :production).order(:paid_at, :id).select { |order| BenefitTickets.receipt(order) }
    end
  end

  def self.key_for(donation)
    return donation.donor_email.strip.downcase if donation.donor_email.present?

    name = donation.donor_name.to_s.squish.downcase
    name.present? ? "name:#{name}" : nil
  end

  private

  # "October 2 · Fall gala, less $40.00 received": what was paid for the
  # order's benefit tickets, less the value of what the buyer received.
  def benefit_line_for(order)
    receipt = BenefitTickets.receipt(order)
    received = ActiveSupport::NumberHelper.number_to_currency(receipt.value_cents / 100.0)
    Line.new(on: order.paid_at.in_time_zone(zone).to_date, words: "#{order.ticket_listing.production.name}, less #{received} received",
             cents: receipt.donation_cents, stated: true)
  end

  # One donation on a letter: its day, what it was for, and the amount.
  # Goods and services are described, with no value stated.
  def line_for(donation)
    on = donation.paid_at.in_time_zone(zone).to_date
    if donation.in_kind?
      Line.new(on: on, words: "#{donation.description}, goods or services", cents: 0, stated: false)
    else
      Line.new(on: on, words: donation.donation_campaign&.name || donation.fund&.name || donation.production&.name || Fund::GENERAL,
               cents: donation.total_cents, stated: true)
    end
  end
end
