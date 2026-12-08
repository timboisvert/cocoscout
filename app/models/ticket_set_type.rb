# frozen_string_literal: true

# One ticket type in a ticket set: what a ticket type holds (TicketTier's
# name, seats, description, where it sells, and bundles), with a price that
# can be left empty to be entered for each production. Its columns carry
# TicketTier's names so the Tickets form's row (manage/ticketing/tier_row)
# draws both.
class TicketSetType < ApplicationRecord
  belongs_to :ticket_set, inverse_of: :types
  belongs_to :bundle_of, class_name: "TicketSetType", foreign_key: :bundle_of_tier_id, optional: true
  has_many :bundles, class_name: "TicketSetType", foreign_key: :bundle_of_tier_id, inverse_of: :bundle_of, dependent: :destroy

  normalizes :name, with: ->(name) { name.to_s.squish }
  normalizes :description, with: ->(text) { text.to_s.squish.presence }

  validates :name, presence: true, length: { maximum: 80 }
  validates :price_cents, numericality: { only_integer: true, greater_than_or_equal_to: 0 }, allow_nil: true
  validates :quantity, numericality: { only_integer: true, greater_than: 0 }, allow_nil: true
  validates :admits, numericality: { only_integer: true, in: 1..20 }
  validates :sells_at, inclusion: { in: TicketTier::SELLS_AT }
  validate :bundles_a_plain_type_of_its_set
  before_validation { bundle? ? self.quantity = nil : self.admits = 1 }

  def bundle? = bundle_of_tier_id.present? || bundle_of.present?

  private

  def bundles_a_plain_type_of_its_set
    return unless bundle?

    base = bundle_of
    errors.add(:base, "A bundle admits one of this set's own ticket types.") if base.nil? || base.ticket_set_id != ticket_set_id || base.bundle? || base == self
  end
end
