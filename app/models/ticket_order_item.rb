# frozen_string_literal: true

# One product line on a ticket order: "2 × Champagne bottle at $45", the tax
# on it, and whether it's been delivered at the show. Name, description,
# price and the revenue rule are copied from the offer when the order is
# made, so later changes to the product never rewrite a sale.
#
# "reserved" while its order is waiting to be paid (it holds nothing; products
# have no stock), "valid" once paid, then refunded or void.
#
# paid_on: nil for a line bought with its order. A line added from the show's
# page (TicketProductAdds) was paid for outside the order: "cash" at the
# door, or "elsewhere" on another site (ticket_source: a bottle bought with
# Ticket Tailor tickets). Those never join the order's totals and are never
# refunded through it.
class TicketOrderItem < ApplicationRecord
  STATUSES = %w[reserved valid refunded void exchanged].freeze
  SOLD_STATUSES = %w[valid].freeze
  PAID_ON = %w[cash elsewhere].freeze

  belongs_to :ticket_order
  belongs_to :organization
  belongs_to :ticket_listing
  belongs_to :ticket_product
  belongs_to :fulfilled_by, class_name: "User", optional: true
  belongs_to :ticket_source, optional: true
  belongs_to :added_by, class_name: "User", optional: true

  has_many :tax_lines, as: :taxable, dependent: :delete_all

  validates :status, inclusion: { in: STATUSES }
  validates :name, presence: true
  validates :quantity, numericality: { only_integer: true, greater_than: 0 }
  validates :unit_price_cents, :tax_cents, numericality: { only_integer: true, greater_than_or_equal_to: 0 }
  validates :fulfilled_quantity, numericality: { only_integer: true, greater_than_or_equal_to: 0 }
  validates :paid_on, inclusion: { in: PAID_ON }, allow_nil: true
  validates :ticket_source, presence: true, if: -> { paid_on == "elsewhere" }

  scope :sold, -> { where(status: SOLD_STATUSES) }
  # Bought with its order, so its money is the order's.
  scope :with_order, -> { where(paid_on: nil) }

  def paid_outside?
    paid_on.present?
  end

  # Where an added line was paid: "Ticket Tailor", "Cash at the door".
  def paid_on_words
    case paid_on
    when "cash" then "Cash at the door"
    when "elsewhere" then ticket_source&.name || "Another site"
    end
  end

  def price_cents
    unit_price_cents * quantity
  end

  def sold?
    SOLD_STATUSES.include?(status)
  end

  def fulfilled?
    fulfilled_quantity >= quantity
  end

  def label
    "#{quantity} × #{name}"
  end
end
