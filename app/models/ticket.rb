# frozen_string_literal: true

# One admission. Its code (in the QR) is what the door scans; a ticket sold on
# another site later carries that site's barcode too, so the same door finds
# it. "reserved" while its order is waiting to be paid; "valid" once paid.
class Ticket < ApplicationRecord
  # "exchanged": moved to another date or changed to another ticket type,
  # where a new ticket took its place (replaced_by).
  STATUSES = %w[reserved valid checked_in refunded void exchanged].freeze
  # Seats these take for good (reserved ones count only while their order's
  # hold lasts — see Ticketing::Inventory).
  SOLD_STATUSES = %w[valid checked_in].freeze

  belongs_to :ticket_order
  belongs_to :ticket_tier
  # The bundle it was bought in ("4 × General for $70"), if any.
  belongs_to :bundle_tier, class_name: "TicketTier", optional: true, inverse_of: :bundle_tickets
  belongs_to :ticket_listing
  # The pass this ticket came with ("Twilight Double Feature"), if any.
  belongs_to :ticket_pass, optional: true
  # The credit pass it was a credit from (punch card, season pass), if any.
  belongs_to :ticket_pass_holding, optional: true
  belongs_to :checked_in_by, class_name: "User", optional: true
  # On a seated date: the seat, or the standing area, this ticket is for.
  belongs_to :seat, optional: true
  belongs_to :seat_section, optional: true

  # The ticket that took this one's place when it was moved or changed. This
  # one's code still scans, as that ticket (Ticket.scanned).
  belongs_to :replaced_by, class_name: "Ticket", optional: true
  has_many :replaced, class_name: "Ticket", foreign_key: :replaced_by_id, inverse_of: :replaced_by, dependent: :nullify

  has_many :tax_lines, as: :taxable, dependent: :delete_all
  # This ticket in a phone's wallet, once someone adds it (WalletPasses).
  # (The pass of whoever holds it now; ones retired by a transfer are among
  # wallet_passes, WalletPasses.retire!.)
  has_one :wallet_pass, -> { live }
  has_many :wallet_passes, dependent: :destroy
  # The transfer this ticket is held under, while someone other than the
  # buyer holds it (TicketTransfers): holder_name and holder_email are that
  # person's. A ticket that replaces this one (moved to another date)
  # carries it along.
  belongs_to :transfer, class_name: "TicketTransfer", foreign_key: :ticket_transfer_id, optional: true, inverse_of: :held_tickets
  has_many :transfers, class_name: "TicketTransfer", dependent: :destroy, inverse_of: :ticket
  # Check-ins taken back at the door, newest last.
  has_many :unchecks, -> { order(:created_at) }, class_name: "TicketUncheck", dependent: :delete_all, inverse_of: :ticket

  validates :status, inclusion: { in: STATUSES }
  validates :code, presence: true, uniqueness: true
  validates :price_cents, :discount_cents, :tax_cents, numericality: { only_integer: true, greater_than_or_equal_to: 0 }

  before_validation :assign_code, on: :create
  # On a seated date every new ticket has a seat (or a standing place): the
  # one chosen for it (Ticketing::SeatPlan), else the best available. Runs
  # inside Ticketing::Inventory.reserve!'s lock, which checked it fits.
  before_create :take_a_seat
  # A benefit ticket keeps the value it was sold with (BenefitTickets), so
  # its receipt and its year-end letter never change after the sale.
  before_create { self.benefit_value_cents ||= BenefitTickets.value_for(ticket_tier) }

  # A ticket saved the ordinary way (a seat move, a new holder's name) brings
  # its pass in a wallet up to date. Most changes skip callbacks (update_all)
  # and call WalletPasses.changed! themselves.
  WALLET_FIELDS = %w[status seat_id seat_section_id holder_name checked_in_at ticket_tier_id code].freeze
  after_update_commit :wallet_pass_changed, if: -> { (saved_changes.keys & WALLET_FIELDS).any? }

  # The part of what was paid for this ticket that is a donation.
  def benefit_donation_cents = benefit_value_cents ? [ price_cents - discount_cents - benefit_value_cents, 0 ].max : 0

  scope :sold, -> { where(status: SOLD_STATUSES) }
  # Still with whoever purchased them: not transferred to someone else.
  scope :with_buyer, -> { where(ticket_transfer_id: nil) }

  # Held by someone the buyer transferred it to, or sent it to as a gift.
  def transferred? = ticket_transfer_id.present?

  # A code nobody has seen: for a new ticket, and for one that changes hands.
  def self.new_code = SecureRandom.urlsafe_base64(16)

  # A ticket by the code in a QR, or by another site's barcode on this date:
  # the ticket as it is now, so a code from the first email finds the ticket
  # that replaced it (Tim, 2026-12-28: nobody holding the first email is
  # turned away).
  def self.scanned(code, listing: nil)
    ticket = find_by(code: code)
    ticket ||= find_by(ticket_listing_id: listing.id, external_barcode: code) if listing
    ticket&.current
  end

  # This ticket, or the one that stands in its place today. A ticket can be
  # replaced more than once (changed to another type, then moved).
  def current
    ticket = self
    10.times do
      break unless ticket.status == "exchanged" && ticket.replaced_by

      ticket = ticket.replaced_by
    end
    ticket
  end

  # The codes of the tickets these replaced, however many times over:
  # { ticket id => [codes] }, for the tickets given.
  def self.earlier_codes(ticket_ids)
    codes = Hash.new { |hash, key| hash[key] = [] }
    stands_for = ticket_ids.index_with { |id| id }
    wave = ticket_ids
    10.times do
      rows = where(replaced_by_id: wave, status: "exchanged").pluck(:id, :code, :replaced_by_id)
      break if rows.empty?

      rows.each do |id, code, replaced_by_id|
        stands_for[id] = stands_for[replaced_by_id]
        codes[stands_for[id]] << code
      end
      wave = rows.map(&:first)
    end
    codes
  end

  # What a guest list or the door calls it: "General", or "General (Twilight
  # Double Feature pass)" when it came with a pass.
  # Its type, plus the bundle it came in, so the door knows to hand over
  # what a "Swag Bag Ticket" includes.
  # The type, and for Pay what you can what this buyer chose to pay:
  # "Pay what you can, $20.00" (the order page and the PDF ticket).
  def type_and_amount
    return type_label unless ticket_tier.pay_what_you_can?

    "#{type_label}, #{ActiveSupport::NumberHelper.number_to_currency((price_cents - discount_cents.to_i) / 100.0)}"
  end

  def type_label
    if ticket_pass then "#{ticket_tier.name} (#{ticket_pass.name} pass)"
    elsif bundle_tier then "#{ticket_tier.name} (#{bundle_tier.name})"
    else ticket_tier.name
    end
  end

  def checked_in?
    status == "checked_in"
  end

  # "Orchestra C 14", "Standing floor", or nil on a general-admission date.
  def seat_label
    return seat.full_label if seat
    return seat_section.name if seat_section

    access_place_label
  end

  # A place held for access on a date sold by count (accessibility plan
  # §4): "Wheelchair space · front left, level with the stage".
  ACCESS_PLACE_LABELS = { "wheelchair" => "Wheelchair space", "companion" => "Companion place" }.freeze

  def access_place_label
    words = ACCESS_PLACE_LABELS[access_place] or return nil
    where = access_place == "wheelchair" ? ticket_listing.show.location_space&.wheelchair_spaces_note.presence : nil
    [ words, where ].compact.join(" · ")
  end

  private

  def wallet_pass_changed = WalletPasses.changed!(self)

  def take_a_seat
    return if seat_id || seat_section_id || !ticket_listing&.seated?

    seating = Ticketing::Seating.new(ticket_listing)
    chosen = Ticketing::SeatPlan.take!(ticket_tier, seating)
    if chosen
      raise Ticketing::Inventory::SoldOut if seating.taken?(chosen.id) || chosen.killed
      self.seat = chosen
      self.seat_section = chosen.seat_section
      return
    end
    # The next person of a party joins its table.
    if (beside = seating.tables.any? ? seating.tables.next_seat(ticket_tier, ticket_order_id) : nil)
      self.seat = beside
      self.seat_section = beside.seat_section
      return
    end
    if ticket_tier.seated_zone?
      pick = Ticketing::BestAvailable.pick(ticket_listing, ticket_tier, 1, seating: seating, accessible: Ticketing::SeatPlan.accessible?)
      # Nothing but accessible seats left: they sell to anyone rather than stay empty.
      pick ||= Ticketing::BestAvailable.pick(ticket_listing, ticket_tier, 1, seating: seating, accessible: true)
      raise Ticketing::Inventory::SoldOut unless pick
      self.seat = pick.seats.first
      self.seat_section = seat.seat_section
    else
      area = ticket_tier.zone_sections.select(&:standing?).find { |a| a.standing_capacity - seating.standing_taken([ a.id ]) > 0 }
      raise Ticketing::Inventory::SoldOut unless area
      self.seat_section = area
    end
  end

  def assign_code
    self.code ||= self.class.new_code
  end
end
