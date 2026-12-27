# frozen_string_literal: true

# A price on a listing — "General $20, 60 seats" — with an optional seat count
# and sales window. Hidden tiers only show once a buyer enters their unlock
# code. Seats left are always counted by Ticketing::Inventory, never stored.
#
# A tier belongs to one show's listing, or to a production's ticketing setup
# (ProductionTicketing). A show that inherits the production's prices holds
# copies of the production's tiers, each pointing at its source_tier.
class TicketTier < ApplicationRecord
  belongs_to :ticket_listing, inverse_of: :ticket_tiers, optional: true
  belongs_to :production_ticketing, inverse_of: :ticket_tiers, optional: true
  belongs_to :source_tier, class_name: "TicketTier", optional: true
  has_many :tickets, dependent: :restrict_with_error
  has_many :copies, class_name: "TicketTier", foreign_key: :source_tier_id, inverse_of: :source_tier, dependent: :nullify
  # A bundle ("4 × General for $70", or one General plus a swag bag for a few
  # dollars more) admits one or more people of another type, using that
  # type's seats; each ticket it makes is that type's ticket.
  belongs_to :bundle_of, class_name: "TicketTier", foreign_key: :bundle_of_tier_id, optional: true
  has_many :bundles, class_name: "TicketTier", foreign_key: :bundle_of_tier_id, inverse_of: :bundle_of, dependent: :nullify
  # The tickets a bundle made (they belong to its type, remembering the bundle).
  has_many :bundle_tickets, class_name: "Ticket", foreign_key: :bundle_tier_id, inverse_of: :bundle_tier, dependent: :restrict_with_error
  has_many :ticket_outside_sales, dependent: :destroy
  # On a seated date, the sections and rows this type sells (its price
  # zone). A copy on a date has its source's zone unless it has one of its
  # own.
  has_many :zones, class_name: "TicketTierZone", dependent: :destroy
  has_many :seat_sections, through: :zones

  normalizes :unlock_code, with: ->(c) { c.to_s.strip.upcase.presence }

  validates :name, presence: true, length: { maximum: 80 }
  validates :price_cents, numericality: { only_integer: true, greater_than_or_equal_to: 0 }
  validates :quantity, numericality: { only_integer: true, greater_than: 0 }, allow_nil: true
  # People one purchase admits: 1 for a ticket; 1 to 20 for a bundle (a
  # "Swag Bag Ticket" is one General plus a bag, Tim 2026-10-13).
  validates :admits, numericality: { only_integer: true, in: 1..20 }
  validate :bundles_a_plain_type_of_its_own
  # A plain ticket admits one; a bundle has no seats of its own (it uses its
  # type's).
  before_validation { bundle? ? self.quantity = nil : self.admits = 1 }
  validates :min_per_order, numericality: { only_integer: true, greater_than: 0 }
  validates :max_per_order, numericality: { only_integer: true, greater_than_or_equal_to: :min_per_order }, allow_nil: true
  validates :unlock_code, presence: true, if: :hidden?
  validate :seats_cover_tickets_sold, if: -> { persisted? && quantity_changed? && quantity }
  validate :one_owner

  # Put away: a type of the way a production or date isn't priced now
  # (Pay what you can, 2026-12-20). Kept, and back when the way is.
  scope :active, -> { where(archived_at: nil, put_away: false) }

  # How a type is priced (Pay what you can, Tim 2026-12-19): a fixed price,
  # or Pay what you can, where each buyer chooses what they pay and
  # price_cents is the minimum (0: any amount). A date priced Pay what you
  # can sells one such type and nothing else.
  PRICINGS = %w[fixed pay_what_you_can].freeze
  PWYC_NAME = "Pay what you can"
  # A minimum, and any paid amount, is at least $1.00: below it the fees take
  # nearly everything.
  PWYC_LEAST_PAID_CENTS = 100
  # The most one ticket can be, a mistyped amount stopped before the card.
  PWYC_MOST_CENTS = 1_000_000
  validates :pricing, inclusion: { in: PRICINGS }
  validate :pay_what_you_can_shape, if: :pay_what_you_can?
  # One way per production or date (Tim, 2026-12-19): a new type can't go
  # on sale beside a live type priced the other way. PricingWay switches.
  validate :one_way_for_its_owner, on: :create, if: -> { source_tier_id.nil? && live? }
  before_validation(if: :pay_what_you_can?) do
    self.price_floor_cents = nil
    self.price_ceiling_cents = nil
    self.good_in_tier_ids = []
  end

  # A benefit ticket (1.6, Nonprofits): part of the price is a donation.
  # benefit_value_cents is the organization's good-faith estimate of what
  # each buyer receives; the rest of the price is the donation. A fixed
  # price only, and a bundle has its type's value for each person it
  # admits. What it does to a sale is BenefitTickets'.
  validates :benefit_value_cents, numericality: { only_integer: true, greater_than_or_equal_to: 0 }, allow_nil: true
  validate { errors.add(:base, "The value of what each buyer receives must be an amount in dollars.") if @benefit_value_not_a_number }
  validate :benefit_value_leaves_a_donation, if: -> { benefit_value_cents && (benefit_value_cents_changed? || price_cents_changed?) }
  before_validation { self.benefit_value_cents = nil if bundle? || pay_what_you_can? }

  scope :pay_what_you_can, -> { where(pricing: "pay_what_you_can") }

  # A type and its price in a sentence: "General $20.00", or "Pay what you
  # can, from $10.00" (a minimum) and "Pay what you can" (none).
  def self.words_with_price(tier)
    money = ->(cents) { ActiveSupport::NumberHelper.number_to_currency(cents / 100.0) }
    return "#{tier.name} #{money.(tier.price_cents.to_i)}" unless tier.pay_what_you_can?

    tier.price_cents.to_i.positive? ? "#{PWYC_NAME}, from #{money.(tier.price_cents)}" : PWYC_NAME
  end
  scope :fixed_price, -> { where(pricing: "fixed") }

  # A date's own say over one ticket type (Tim, 2026-10-07), from the ⋯ menu
  # on its ticketing page: on sale; marked sold out (still on the ticket
  # page, greyed, nobody can buy it, though managers can still give it as a
  # comp); or unlisted ("Hidden": gone from the ticket page). Never copied
  # down from the production (ProductionTicketingSync leaves it alone), so a
  # date keeps following the production's prices while saying this for
  # itself. Not to be confused with `hidden`, the code-unlocked type.
  AVAILABILITIES = %w[on_sale sold_out unlisted].freeze
  AVAILABILITY_LABELS = { "on_sale" => "On sale", "sold_out" => "Sold out", "unlisted" => "Hidden" }.freeze
  validates :availability, inclusion: { in: AVAILABILITIES }

  # Where it sells (Tim, 2026-10-18): a "$15 in advance" type is online
  # only and a "$20 at the door" type is door only, so the ticket page shows
  # one and the door the other, and nobody picks wrong.
  SELLS_AT = %w[everywhere online door].freeze
  SELLS_AT_LABELS = { "everywhere" => "Online and at the door", "online" => "Online only", "door" => "At the door only" }.freeze
  validates :sells_at, inclusion: { in: SELLS_AT }

  # The parts of the chart this type sells on a seated date (TicketTierZone:
  # a section, or some of its rows): its own zone; else, for a lower price
  # that owns no seats (Student, Senior), the zones of the types it is good
  # in; else its source's (a date's copy of a production type); else none. A
  # bundle's are its type's.
  def zone_parts
    return base_tier.zone_parts if bundle?

    @zone_parts ||= begin
      own = zones.includes(:seat_section).to_a
      if own.any? then own
      elsif good_in_tier_ids.any? then TicketTier.where(id: good_in_tier_ids, good_in_tier_ids: []).flat_map(&:zone_parts)
      elsif source_tier then source_tier.zone_parts
      else []
      end
    end
  end

  # A lower price that owns no seats: good in other types' zones.
  def lower_price? = good_in_tier_ids.any? || (source_tier_id.present? && zones.none? && source_tier&.lower_price? == true)

  def zone_sections = zone_parts.map(&:seat_section).uniq
  def zone_section_ids = zone_sections.map(&:id)

  # section id => :all, or the set of its rows this type sells.
  def zone_cover
    @zone_cover ||= zone_parts.each_with_object({}) do |part, cover|
      if part.whole? || cover[part.seat_section_id] == :all
        cover[part.seat_section_id] = :all
      else
        (cover[part.seat_section_id] ||= Set.new).merge(part.row_labels)
      end
    end
  end

  # Whether this type sells that seat: the one rule for a seat and a type.
  def sells_seat?(seat)
    return false unless seat

    rows = zone_cover[seat.seat_section_id]
    rows == :all || (rows.present? && rows.include?(seat.row_label))
  end

  # Sold by the seat (any seated section in its zone) or by count (a standing area).
  def seated_zone? = zone_sections.any?(&:seated?)

  def reload(*)
    @zone_parts = @zone_cover = nil
    super
  end

  def sells_online?
    sells_at != "door"
  end

  def sells_at_door?
    sells_at != "online"
  end

  def sells_at_words
    sells_at == "everywhere" ? nil : SELLS_AT_LABELS[sells_at]
  end

  # The door can sell it right now.
  def door_sellable?
    available? && sells_at_door?
  end

  # What buyers get: the type's own say, or a bundle following its type (a
  # "4 × General" can't sell General's seats once General is sold out or
  # hidden).
  def effective_availability
    return availability unless availability == "on_sale" && bundle? && bundle_of

    bundle_of.availability
  end

  def available?
    effective_availability == "on_sale"
  end

  def marked_sold_out?
    effective_availability == "sold_out"
  end

  def unlisted?
    effective_availability == "unlisted"
  end

  # A ticket type that admits people of another type for its own price.
  def bundle?
    bundle_of_tier_id.present?
  end

  # The type whose tickets (and seats) a purchase of this one uses.
  def base_tier
    bundle? ? bundle_of : self
  end

  # One purchase's price split into one ticket per person: $70 for 4 is
  # [1750, 1750, 1750, 1750]; any odd cents go to the first tickets, so they
  # always add up to the price.
  # What this type costs on a date right now, rules applied (TicketPricing).
  def current_price_cents(listing)
    TicketPricing.current_price_cents(listing, self)
  end

  def seat_prices(cents = price_cents)
    self.class.split(cents, admits.to_i.clamp(1, 20))
  end

  # Dollars as typed in the ticket type's window; empty takes it off.
  def benefit_value=(dollars)
    typed = dollars.to_s.delete("$,").strip
    amount = Float(typed, exception: false)
    @benefit_value_not_a_number = typed.present? && amount.nil?
    self.benefit_value_cents = amount && (amount * 100).round
  end

  def benefit? = base_tier&.benefit_value_cents.present?

  # What one purchase's buyers receive: the type's value, for each person a bundle admits.
  def benefit_received_cents = benefit? ? base_tier.benefit_value_cents * admits.to_i.clamp(1, 20) : 0

  # The part of one purchase's price that is a donation.
  def benefit_donation_cents = benefit? ? [ price_cents - benefit_received_cents, 0 ].max : 0

  def self.split(cents, parts)
    base, extra = cents.to_i.divmod(parts)
    Array.new(parts) { |i| base + (i < extra ? 1 : 0) }
  end

  # How many of this type's purchases fit in `seats` seats.
  def units_for(seats)
    seats.nil? ? nil : seats / admits.to_i.clamp(1, 20)
  end

  def free?
    price_cents.zero? && !pay_what_you_can?
  end

  # Selling or ready to sell: not retired, and not the put-away way of a
  # date or production priced the other way (PricingWay).
  def live? = archived_at.nil? && !put_away

  def pay_what_you_can? = pricing == "pay_what_you_can"

  def benefit_value_leaves_a_donation
    return if benefit_value_cents < price_cents

    errors.add(:base, "The value of what each buyer receives has to be less than the price, so that part of the price is a donation.")
  end

  # The least a buyer can pay for one ticket (0: any amount).
  def minimum_cents = pay_what_you_can? ? price_cents : nil

  # People sold on it (a bundle: people its purchases admitted).
  def sold_count
    (bundle? ? bundle_tickets : tickets).where(status: Ticket::SOLD_STATUSES).count
  end

  # A type the show no longer sells: deleted outright when no ticket was ever
  # bought on it, archived (so those tickets keep their type) when one was.
  # One holding tickets another site sold is kept too: deleting it would
  # drop those numbers and leave the show's financials saying they sold.
  def retire!
    if tickets.exists? || bundle_tickets.exists? || ticket_outside_sales.exists?
      update_columns(archived_at: Time.current, updated_at: Time.current) if archived_at.nil?
    else
      destroy!
    end
  end

  # Can be bought online right now.
  def selling?(at = Time.current)
    available? && sells_online? && in_sales_window?(at)
  end

  # On the ticket page: buyable, or marked sold out (shown, greyed). A type
  # sold only at the door is never on the page.
  def listed?(at = Time.current)
    !unlisted? && sells_online? && in_sales_window?(at)
  end

  def in_sales_window?(at = Time.current)
    archived_at.nil? && !put_away &&
      (sales_start_at.nil? || sales_start_at <= at) &&
      (sales_end_at.nil? || at < sales_end_at)
  end

  private

  def one_owner
    errors.add(:base, "A ticket type belongs to a show or to a production, not both") if ticket_listing && production_ticketing
    errors.add(:base, "A ticket type needs a show or a production") unless ticket_listing || production_ticketing
  end

  def seats_cover_tickets_sold
    sold = sold_count
    errors.add(:quantity, "can't be fewer than the #{sold} already sold") if quantity < sold
  end

  # One ticket, no bundle of it, no bundle on it, no lower price riding on
  # another type's seats, no pricing rule's floor or ceiling, and a minimum
  # of nothing or $1.00 and up.
  def pay_what_you_can_shape
    errors.add(:base, "Pay what you can can't be a bundle") if bundle?
    errors.add(:price_cents, "Enter a minimum amount of at least $1.00, or turn off the minimum.") if price_cents.to_i.between?(1, PWYC_LEAST_PAID_CENTS - 1)
  end

  def one_way_for_its_owner
    owner = production_ticketing || ticket_listing
    return unless owner&.persisted?
    return unless owner.ticket_tiers.where(archived_at: nil, put_away: false).where.not(pricing: pricing).exists?

    errors.add(:base, pay_what_you_can? ? "These dates are priced at a fixed price. Switch them to Pay what you can first." : "These dates are priced Pay what you can now, so a fixed-price type can't be added. Reload the page to see how they are priced.")
  end

  def bundles_a_plain_type_of_its_own
    return unless bundle?

    base = bundle_of
    same_home = base && base.ticket_listing_id == ticket_listing_id && base.production_ticketing_id == production_ticketing_id
    errors.add(:bundle_of_tier_id, "must be one of this show's ticket types") unless same_home && !base.bundle? && base.id != id
  end
end
