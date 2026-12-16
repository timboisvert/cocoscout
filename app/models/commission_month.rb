# frozen_string_literal: true

# A rep's month, closed. A month closes on the 5th of the next one, once its
# fees have settled; its figure is written down here and never changes. A
# refund that arrives later lands in the month that is open. A month that
# ends below zero carries into the next: a rep never pays money back.
#
# Marking one as paid is a record. It moves no money.
class CommissionMonth < ApplicationRecord
  CLOSES_ON_DAY = 5
  PAID_HOW = { "bank_transfer" => "Bank transfer", "check" => "Check", "cash" => "Cash", "other" => "Another way" }.freeze

  belongs_to :sales_rep
  belongs_to :paid_by, class_name: "User", optional: true

  validates :paid_how, inclusion: { in: PAID_HOW.keys }, allow_nil: true

  scope :newest, -> { order(month: :desc) }
  scope :paid, -> { where.not(paid_on: nil) }
  scope :ready, -> { where(paid_on: nil) }

  def self.closed?(rep, month) = exists?(sales_rep: rep, month: month)

  # The month something counts in: its own, or the first one after the last
  # that closed.
  def self.counting_month(rep, date)
    last = where(sales_rep: rep).maximum(:month)
    [ date.beginning_of_month, last&.next_month ].compact.max
  end

  # Closes every month whose 5th has come, oldest first.
  def self.close_due!(rep, today: Date.current)
    last_due = (today.day >= CLOSES_ON_DAY ? today.prev_month : today.prev_month(2)).beginning_of_month
    month = where(sales_rep: rep).maximum(:month)&.next_month || rep.commission_entries.minimum(:month)
    while month && month <= last_due
      close!(rep, month)
      month = month.next_month
    end
  end

  def self.close!(rep, month)
    rep.with_lock do
      before = where(sales_rep: rep, month: ...month).order(:month).last
      create!(sales_rep: rep, month: month, closed_at: Time.current, earned_cents: rep.commission_entries.for_month(month).sum(:commission_cents),
              carried_in_cents: [ before&.total_cents.to_i, 0 ].min)
    end
  end

  # What the month came to, with anything below zero brought from the last.
  def total_cents = earned_cents + carried_in_cents
  def owed_cents = [ total_cents, 0 ].max
  def paid? = paid_on.present?
  # Nothing to pay: it came to nothing, or less.
  def ready? = !paid? && owed_cents.positive?

  def mark_paid!(on:, how:, note: nil, by: nil)
    update!(paid_on: on, paid_how: how, paid_note: note.presence, paid_by: by)
  end
end
