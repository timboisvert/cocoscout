# frozen_string_literal: true

# A single line in a performer's (or contractor's) company-wide payout ledger.
#
# A payee's balance with an organization is the SUM of amount_cents across their
# entries — always derived, never cached. This makes the balance impossible to
# drift (unlike the old PersonAdvance#remaining_balance cache).
#
# Sign convention:
#   earning   → positive  (org owes the payee more)
#   advance   → negative  (org already fronted money; nets against earnings)
#   payout    → negative  (money actually sent / recorded as paid)
#   adjustment/reversal → signed as needed
#
# Idempotency: `post!` upserts on (source, entry_type, category), so re-posting
# the same source (e.g. a payout line item on every recalculation) never
# double-counts. The category is part of the key because one payout item paying
# someone for both staff work and performing posts one payout entry per
# category (see PayoutBatchItem#category_split).
class PayoutLedgerEntry < ApplicationRecord
  ENTRY_TYPES = %w[earning advance payout adjustment reversal].freeze
  # Which kind of money an entry is: "performer" (shows, contractors, course
  # and contract money, advances — netted against each other) or "staffing"
  # (staff pay — paid as entered, never netted against advances). Both ride
  # the one payout run; the category keeps their balances apart.
  CATEGORIES = %w[performer staffing].freeze

  belongs_to :organization
  belongs_to :payee, polymorphic: true
  belongs_to :source, polymorphic: true, optional: true

  validates :entry_type, inclusion: { in: ENTRY_TYPES }
  validates :category, inclusion: { in: CATEGORIES }
  validates :amount_cents, numericality: { only_integer: true }
  validates :currency, presence: true
  validates :occurred_at, presence: true

  # Every row is the detail behind the books' "Owed to performers and staff" (BooksPoster).
  after_commit :post_to_books, on: %i[create update]
  after_commit :remove_from_books, on: :destroy

  scope :earnings, -> { where(entry_type: "earning") }
  scope :advances, -> { where(entry_type: "advance") }
  scope :payouts, -> { where(entry_type: "payout") }
  scope :for_payee, ->(payee) { where(payee: payee) }
  scope :for_category, ->(category) { category ? where(category: category) : all }

  # Idempotently record (or update) the ledger entry for a given source.
  # When a source + entry_type already exists, its amount/description are
  # refreshed in place — so recalculating a payout re-states the earning
  # rather than adding a second one.
  def self.post!(organization:, payee:, entry_type:, amount_cents:, source: nil,
                 description: nil, occurred_at: Time.current, currency: "usd", category: "performer")
    attrs = {
      organization: organization,
      payee: payee,
      amount_cents: amount_cents,
      description: description,
      occurred_at: occurred_at,
      currency: currency,
      category: category
    }

    if source
      entry = find_or_initialize_by(
        source_type: source.class.polymorphic_name,
        source_id: source.id,
        entry_type: entry_type,
        category: category
      )
      entry.assign_attributes(attrs)
      entry.save!
      entry
    else
      create!(attrs.merge(entry_type: entry_type))
    end
  end

  # Remove the entry a source posted (e.g. a payout was voided). Safe no-op if
  # nothing was posted.
  def self.unpost!(source:, entry_type:)
    return 0 unless source

    rows = where(
      source_type: source.class.polymorphic_name,
      source_id: source.id,
      entry_type: entry_type
    )
    # delete_all skips callbacks, so the books are told here.
    rows.each { |row| BooksPoster.remove!(row) }
    rows.delete_all
  end

  private

  # The row as it stands in the database, never an older copy of it held in
  # memory: the books are restated from what was saved.
  def post_to_books
    row = self.class.find_by(id: id)
    BooksPoster.post!(row) if row
  end

  def remove_from_books
    BooksPoster.remove!(self)
  end
end
