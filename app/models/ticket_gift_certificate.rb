# frozen_string_literal: true

# A gift certificate: something the organization issues and nobody pays
# for (a raffle prize, an apology, a perk, a thank-you), worth an amount or
# a number of tickets, used at checkout (TicketGiftCertificates does the
# holding, redeeming, and returning). Good for every show the organization
# sells, or only the productions and dates in its scopes.
#
# 1.7 (the Ticketing Growth plan, section 4): it's a discount, not money
# owed. Nothing goes in Books when one is issued; when it's used it comes
# off the tickets' prices, so sales tax is on what the buyer pays and a
# ticket it brings to $0 carries no 50 cents, like a comp. One in tickets
# brings that many tickets to $0. Its front says PROMOTIONAL and any
# expiry date in capitals (front_words).
#
# promotional is false only for a certificate that was sold for money
# before 1.7, or that already paid for an order as money: that one stays
# money owed (Gift certificates outstanding) and pays like a card, as it
# did. It becomes a gift card in 1.8.
#
# Where it came from is origin: issued by hand, one of a batch, an apology
# with a refund, a membership's perk, or a donor's thank-you (with the
# order, membership, or donation as its source).
#
# What was paid for it (the 1.7 plan's "Fix on main first" item 2; Tim,
# 2026-12-13): paid_cents is nil until it's recorded (every certificate
# issued before then), 0 for one given away, and otherwise what it was sold
# for, into the bank or the door cash (paid_into) on paid_on. Books posts it
# (BooksOutsidePoster.post_gift_certificate!).
class TicketGiftCertificate < ApplicationRecord
  # The patron this belongs to (Patrons, the 1.7 plan's §3).
  include PatronSource

  SCOPES = %w[any some].freeze
  ORIGINS = %w[issued batch apology membership donation].freeze
  PAID_INTO = { "bank" => "the bank", "door_cash" => "the door cash" }.freeze
  # No 0/O or 1/I, so a code reads right over the phone. Twelve characters
  # from 31 is about 59 bits: with the checkout's tries capped (rack_attack,
  # TicketCheckoutsController), guessing one is hopeless.
  CODE_ALPHABET = "ABCDEFGHJKMNPQRSTUVWXYZ23456789".chars.freeze
  CODE_LENGTH = 12
  CODE_FORMAT = /\AGIFT-[A-Z2-9]{4}-[A-Z2-9]{4}-[A-Z2-9]{4}\z/
  CODE_EXAMPLE = "GIFT-XXXX-XXXX-XXXX"

  belongs_to :organization
  belongs_to :issued_by, class_name: "User", optional: true
  belongs_to :voided_by, class_name: "User", optional: true
  belongs_to :batch, class_name: "TicketGiftCertificateBatch", foreign_key: :ticket_gift_certificate_batch_id, optional: true, inverse_of: :certificates
  belongs_to :source, polymorphic: true, optional: true
  has_many :scopes, class_name: "TicketGiftCertificateScope", dependent: :destroy
  has_many :redemptions, class_name: "TicketGiftCertificateRedemption", dependent: :destroy
  has_many :ticket_orders, dependent: :nullify
  has_many :ticket_purchases, dependent: :nullify

  normalizes :code, with: ->(c) { c.to_s.strip.upcase }
  normalizes :recipient_email, with: ->(e) { e.to_s.strip.downcase.presence }

  validates :code, presence: true, uniqueness: true, format: { with: CODE_FORMAT }
  validates :amount_cents, numericality: { only_integer: true, greater_than: 0 }, unless: :in_tickets?
  validates :amount_cents, numericality: { equal_to: 0 }, if: :in_tickets?
  validates :tickets_count, numericality: { only_integer: true, greater_than: 0, less_than_or_equal_to: 50 }, allow_nil: true
  validates :remaining_tickets, numericality: { only_integer: true, greater_than_or_equal_to: 0 }, if: :in_tickets?
  validates :origin, inclusion: { in: ORIGINS }
  validates :remaining_cents, numericality: { only_integer: true, greater_than_or_equal_to: 0 }
  validates :scope, inclusion: { in: SCOPES }
  validates :recipient_email, format: { with: URI::MailTo::EMAIL_REGEXP }, allow_nil: true
  validates :recipient_name, :note, length: { maximum: 200 }
  validates :paid_cents, numericality: { only_integer: true, greater_than_or_equal_to: 0 }, allow_nil: true
  validates :paid_into, inclusion: { in: PAID_INTO.keys }, if: -> { paid_cents.to_i.positive? }
  validate :paid_no_more_than_its_value

  before_validation :assign_code, on: :create
  before_validation { self.amount_cents = 0 if in_tickets? && amount_cents.nil? }
  before_validation { self.remaining_cents = amount_cents if remaining_cents.nil? }
  before_validation { self.remaining_tickets = tickets_count if in_tickets? && remaining_tickets.nil? }
  # Money was paid for it, so it's money owed and never promotional.
  before_validation { self.promotional = false if paid_cents.to_i.positive? }
  before_validation { self.paid_into = nil unless paid_cents.to_i.positive? }
  # Its sale, and its void, in Books; nothing until what was paid is
  # recorded, and never anything for a promotional one (nobody paid).
  after_commit -> { BooksOutsidePoster.post_gift_certificate!(self) }, on: %i[create update],
                                                                       if: -> { !paid_cents.nil? || previous_changes.key?("paid_cents") }

  scope :live, -> { where(voided_at: nil) }
  scope :promotional, -> { where(promotional: true) }
  scope :unexpired, ->(on = Date.current) { where("expires_on IS NULL OR expires_on >= ?", on) }
  # Still good for something: not voided, not expired, and not used up.
  scope :usable, ->(on = Date.current) { live.unexpired(on).where("remaining_cents > 0 OR remaining_tickets > 0") }

  # The one place a certificate's recipient is saved (issuing by hand, a
  # batch's email list, an apology, a perk, a thank-you, and Send on its
  # page all come through here). 1.7's patron record attaches here.
  def assign_recipient(name: nil, email: nil)
    self.recipient_name = name.to_s.strip.presence
    self.recipient_email = email.to_s.strip.downcase.presence
    self
  end

  # A code as a buyer typed it: "gift 7k3m q9xd n4pw" is GIFT-7K3M-Q9XD-N4PW.
  def self.normalize_code(raw)
    letters = raw.to_s.upcase.gsub(/[^A-Z0-9]/, "")
    letters = letters.delete_prefix("GIFT")
    return raw.to_s.strip.upcase if letters.length != CODE_LENGTH

    "GIFT-#{letters.scan(/.{4}/).join('-')}"
  end

  def self.generate_code
    loop do
      body = Array.new(CODE_LENGTH) { CODE_ALPHABET[SecureRandom.random_number(CODE_ALPHABET.size)] }.join
      code = "GIFT-#{body.scan(/.{4}/).join('-')}"
      return code unless exists?(code: code)
    end
  end

  def voided?
    voided_at.present?
  end

  # Worth a number of tickets, not an amount.
  def in_tickets? = !tickets_count.nil?

  # Money owed: sold before 1.7, and paid with like a card.
  def sold? = !promotional?

  def expired?(on = Date.current)
    expires_on.present? && expires_on < on
  end

  def nothing_left?
    in_tickets? ? remaining_tickets.to_i.zero? : remaining_cents.zero?
  end

  def spent?
    !voided? && nothing_left?
  end

  def untouched?
    in_tickets? ? remaining_tickets == tickets_count : remaining_cents == amount_cents
  end

  # Can be used at checkout right now.
  def usable?
    !voided? && !expired? && !nothing_left?
  end

  # "$10.00" or "2 tickets": what it's worth.
  def worth_words
    in_tickets? ? "#{tickets_count} #{'ticket'.pluralize(tickets_count)}" : money(amount_cents)
  end

  # "$4.00" or "1 ticket": what's still on it.
  def left_words
    in_tickets? ? "#{remaining_tickets} #{'ticket'.pluralize(remaining_tickets)}" : money(remaining_cents)
  end

  # "EXPIRES JUNE 30, 2027", or nil for one that never does.
  def expiry_capitals
    expires_on && "EXPIRES #{expires_on.strftime('%B %-d, %Y').upcase}"
  end

  # What the front says, in capitals, on the printed certificate, the
  # email, and the page a holder sees: PROMOTIONAL and any expiry date.
  # Nothing for one that was sold.
  def front_words
    return [] unless promotional?

    [ "PROMOTIONAL", expiry_capitals ].compact
  end

  # "promotional, expires November 30, 2027" for the manager's list.
  def terms_words
    return nil unless promotional?

    expires_on ? "promotional, expires #{expires_on.strftime('%B %-d, %Y')}" : "promotional, never expires"
  end

  # Good for this date? Any show, or one of its scopes names the date's
  # production (every date) or the date itself.
  def covers?(listing)
    return true if scope == "any"

    scopes.any? do |s|
      s.production_id == listing.production_id && (s.ticket_listing_id.nil? || s.ticket_listing_id == listing.id)
    end
  end

  # "any show", "Late Night Cabaret", "Late Night Cabaret (3 dates) and
  # Winter Follies": what it's good for, in words.
  def good_for_words
    return "any show" if scope == "any"
    return "#{scopes.first.production.name}, any date" if scopes.size == 1 && scopes.first.ticket_listing_id.nil?

    scopes.includes(:production).group_by(&:production).map do |production, rows|
      dates = rows.count(&:ticket_listing_id)
      dates.positive? ? "#{production.name} (#{dates} #{'date'.pluralize(dates)})" : production.name
    end.sort.to_sentence
  end

  # The productions it's good for, by name (for a buyer told where it works).
  def production_names
    scopes.includes(:production).map { |s| s.production.name }.uniq.sort
  end

  def paid_recorded? = !paid_cents.nil?
  def given_away? = paid_cents&.zero?

  # "Given away", "$40.00, into the bank on Dec 13, 2026", or nil when it
  # isn't recorded.
  def paid_words
    return nil unless paid_recorded?
    return "Given away" if given_away?

    money = ->(cents) { ActiveSupport::NumberHelper.number_to_currency(cents / 100.0) }
    words = "#{money.call(paid_cents)}, into #{PAID_INTO.fetch(paid_into, 'the bank')}#{" on #{paid_on.strftime('%b %-d, %Y')}" if paid_on}"
    gap = amount_cents - paid_cents
    gap.positive? ? "#{words}. The other #{money.call(gap)} was given away." : words
  end

  def status_words
    return "Voided" if voided?
    return "Used" if spent?
    return "Expired" if expired?
    return "Unused" if untouched?

    "#{left_words} left"
  end

  private

  def money(cents) = ActiveSupport::NumberHelper.number_to_currency(cents / 100.0)

  def paid_no_more_than_its_value
    return if paid_cents.nil? || amount_cents.nil? || paid_cents <= amount_cents

    errors.add(:base, "What was paid for it can't be more than its value.")
  end

  def assign_code
    self.code = self.class.generate_code if code.blank?
  end
end
