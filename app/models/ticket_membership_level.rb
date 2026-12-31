# frozen_string_literal: true

# A membership an organization sells (advanced ticketing §2b), defined from
# a menu of perks, each on or off: a percentage off tickets, early access
# N days before public on-sale, free date exchanges, better seats (a
# members-only block of held seats), a free section upgrade, and anything
# else written as a line of its own. Nothing is bundled in by default.
class TicketMembershipLevel < ApplicationRecord
  STATUSES = %w[draft on_sale closed].freeze
  STATUS_LABELS = { "draft" => "Draft", "on_sale" => "On sale", "closed" => "Closed" }.freeze

  belongs_to :organization
  has_many :memberships, class_name: "TicketMembership", foreign_key: :ticket_membership_level_id, dependent: :restrict_with_error, inverse_of: :level

  validates :name, presence: true, length: { maximum: 80 }
  validates :status, inclusion: { in: STATUSES }
  validates :price_cents, numericality: { only_integer: true, greater_than_or_equal_to: 0 }
  validates :period_months, numericality: { only_integer: true, greater_than: 0, less_than_or_equal_to: 36 }
  validates :discount_percent, numericality: { only_integer: true, greater_than_or_equal_to: 0, less_than_or_equal_to: 100 }
  validates :presale_days, numericality: { only_integer: true, greater_than_or_equal_to: 0, less_than_or_equal_to: 365 }

  scope :on_sale, -> { where(status: "on_sale") }
  scope :in_order, -> { order(:position, :id) }

  def status_label = STATUS_LABELS.fetch(status)

  def extras_list = extras.to_s.lines.map(&:strip).reject(&:blank?)

  PERKS = %w[discount_percent presale_days free_exchanges better_seats section_upgrade extras].freeze

  # The perks as they are today: what a membership copies when it is made.
  def perks_now = attributes.slice(*PERKS)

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
    words + perks[:extras].to_s.lines.map(&:strip).reject(&:blank?)
  end

  def period_words
    period_months == 12 ? "a year" : "#{period_months} #{'month'.pluralize(period_months)}"
  end
end
