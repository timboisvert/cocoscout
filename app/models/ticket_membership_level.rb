# frozen_string_literal: true

# A membership an organization sells (advanced ticketing §2b), defined from
# a menu of perks, each on or off: a percentage off tickets, early access
# N days before public on-sale, free date exchanges, better seats (a
# members-only block of held seats), a free section upgrade, and the
# organization's own perks (TicketMembershipPerk), checked off from its one
# list. Nothing is bundled in by default. A level also chooses how its
# members can pay (renews_on_card, pays_monthly), within what Ticketing
# settings → Renewals and monthly payments allows.
class TicketMembershipLevel < ApplicationRecord
  STATUSES = %w[draft on_sale closed].freeze
  STATUS_LABELS = { "draft" => "Draft", "on_sale" => "On sale", "closed" => "Closed" }.freeze

  belongs_to :organization
  has_many :memberships, class_name: "TicketMembership", foreign_key: :ticket_membership_level_id, dependent: :restrict_with_error, inverse_of: :level
  # The organization's own perks checked off on this level (Memberships → Perks).
  has_many :level_perks, class_name: "TicketMembershipLevelPerk", foreign_key: :ticket_membership_level_id, dependent: :destroy, inverse_of: :level
  has_many :own_perks, -> { in_order }, through: :level_perks, source: :perk

  validates :name, presence: true, length: { maximum: 80 }
  validates :status, inclusion: { in: STATUSES }
  validates :price_cents, numericality: { only_integer: true, greater_than_or_equal_to: 0 }
  validates :period_months, numericality: { only_integer: true, greater_than: 0, less_than_or_equal_to: 36 }
  validates :discount_percent, numericality: { only_integer: true, greater_than_or_equal_to: 0, less_than_or_equal_to: 100 }
  validates :presale_days, numericality: { only_integer: true, greater_than_or_equal_to: 0, less_than_or_equal_to: 365 }

  scope :on_sale, -> { where(status: "on_sale") }
  scope :in_order, -> { order(:position, :id) }

  def status_label = STATUS_LABELS.fetch(status)

  # The organization's own perks on this level, by name, in the list's order.
  def extras_list = own_perks.map(&:name)

  # What CocoScout carries out, then "extras": the organization's own perks
  # by name, one on each line.
  PERKS = %w[discount_percent presale_days free_exchanges better_seats section_upgrade certificate_cents guest_tickets extras].freeze

  # The perks as they are today: what a membership copies when it is made,
  # its own perks by name.
  def perks_now = attributes.slice(*PERKS).merge("extras" => extras_list.join("\n"))

  # The extras column is what this level's own perks were before they were
  # records (1.7). It's kept in step until it's dropped in a later release,
  # since the code before this reads it.
  def sync_extras!
    own_perks.reset
    update_column(:extras, extras_list.join("\n"))
  end

  # The perks, one line each, in plain words.
  def perk_words = self.class.perk_words(perks_now)

  def self.perk_words(perks)
    perks = perks.to_h.with_indifferent_access
    percent = perks[:discount_percent].to_i
    days = perks[:presale_days].to_i
    words = []
    words << "#{percent}% off tickets" if percent.positive?
    words << "Tickets #{days} #{'day'.pluralize(days)} before everyone else" if days.positive?
    words << "Date exchanges at no charge" if perks[:free_exchanges]
    words << "Better seats: a block held for members" if perks[:better_seats]
    words << "A section upgrade at no charge when seats are open" if perks[:section_upgrade]
    certificate = perks[:certificate_cents].to_i
    guests = perks[:guest_tickets].to_i
    words << "A #{ActiveSupport::NumberHelper.number_to_currency(certificate / 100.0, precision: (certificate % 100).zero? ? 0 : 2)} gift certificate when you join and each time you renew" if certificate.positive?
    words << "#{guests} #{'ticket'.pluralize(guests)} to bring a friend" if guests.positive?
    words + perks[:extras].to_s.lines.map(&:strip).reject(&:blank?)
  end

  def period_words
    period_months == 12 ? "a year" : "#{period_months} #{'month'.pluralize(period_months)}"
  end
end
