# frozen_string_literal: true

# A pack of emails for Newsletters that an organization bought: 1,000 at a
# time, bought ahead in the Buy emails window or on the send window when an
# email needs more than is left.
#
# The plan changes only the price (Tim, 2026-12-06: "Change to $5 for 1000
# on pro and $10 for 1000 on producer"):
#   - on Pro it goes on the organization's next monthly bill as its own line
#     (UsageInvoiceCorrection), never charged by itself;
#   - on the Producer plan, which has no monthly bill, it is paid by card
#     when it is bought (EmailPackPurchase), and so is a Pro organization's
#     while a monthly bill of its own is unpaid.
#
# What a pack paid for never expires and stays the organization's on any
# plan (FollowerEmailAllowance). A pack is given back only while none of it
# is used (Tim, 2026-12-06), by a superadmin: its emails leave with it.
class FollowerEmailBlock < ApplicationRecord
  EMAILS = 1_000
  PRODUCER_PRICE_CENTS = 1_000
  PRO_PRICE_CENTS = 500
  # How many thousands the Buy emails window offers.
  SIZES = [ 1, 2, 5 ].freeze
  PAID_BY = %w[bill card].freeze
  # Bought within KEEPS_BUYING_DAYS, this many emails is where Pro costs
  # less than packs: the one time the Buy emails window mentions Pro.
  KEEPS_BUYING_EMAILS = 5_000
  KEEPS_BUYING_DAYS = 30

  belongs_to :organization
  belongs_to :bought_by, class_name: "User", optional: true
  belongs_to :follower_email, optional: true
  belongs_to :refunded_by, class_name: "User", optional: true

  validates :emails, :price_cents, numericality: { greater_than: 0 }
  validates :paid_by, inclusion: { in: PAID_BY }

  before_validation do
    self.emails ||= EMAILS
    self.price_cents ||= self.class.price_cents_for(organization) * (emails / EMAILS)
  end

  # CocoScout's superadmins hear about each one (SuperadminNotices).
  after_create_commit { SuperadminNotices.follower_email_block_bought(self) }
  # One paid by card is CocoScout's income the day it is paid; one on the
  # bill is counted with the bill.
  after_commit -> { CocoScoutLedgerPoster.post_for!(self) }, if: :card?

  scope :bought_in, ->(month) { where(created_at: month.beginning_of_month.beginning_of_day..month.end_of_month.end_of_day) }
  scope :kept, -> { where(refunded_at: nil) }
  scope :on_the_bill, -> { where(paid_by: "bill") }
  scope :by_card, -> { where(paid_by: "card") }

  # What 1,000 emails cost this organization today.
  def self.price_cents_for(organization)
    organization&.on_paid_plan? ? PRO_PRICE_CENTS : PRODUCER_PRICE_CENTS
  end

  # Whether a pack is paid by card when bought: the Producer plan always,
  # and Pro while one of its monthly bills is unpaid (nothing more goes on a
  # bill that isn't being paid).
  def self.by_card?(organization)
    !organization.on_paid_plan? || bill_unpaid?(organization)
  end

  def self.bill_unpaid?(organization)
    organization.billing_invoices.any?(&:to_pay_after_failure?)
  end

  # The organization keeps buying: the Buy emails window may say what Pro
  # would cost it (Tim, 2026-12-06: "maybe you should switch to pro if they
  # keep buying"), and nowhere else.
  def self.keeps_buying?(organization)
    return false if organization.on_paid_plan?

    organization.follower_email_blocks.kept.where(created_at: KEEPS_BUYING_DAYS.days.ago..).sum(:emails) >= KEEPS_BUYING_EMAILS
  end

  def card? = paid_by == "card"
  def refunded? = refunded_at.present?

  # None of it is used yet. Packs are used oldest first, so this one is
  # untouched while the packs before it cover every paid email sent.
  def untouched?
    return false if refunded?

    before = organization.follower_email_blocks.kept.where("follower_email_blocks.id < ?", id).sum(:emails)
    organization.follower_emails.sum(:paid_emails_used) <= before
  end
end
