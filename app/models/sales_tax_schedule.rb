# frozen_string_literal: true

# Where and when an organization pays one sales tax (Tim, 2026-11-28): the
# organization enters it once, from the agency's letter or its account with
# the agency, and the Sales tax page works out each return from it: when it
# is due, a reminder, and a walk-through. CocoScout never decides which
# taxes apply or where they go.
#
# Keyed by the tax's name on receipts (tax_lines.name), not a tax_rates row:
# a rate that changes retires its row, and the tax carries on under its name.
# The register's sales tax has no name of its own; it joins the return of
# the one schedule that says includes_register, or has a schedule to itself
# under REGISTER_NAME.
class SalesTaxSchedule < ApplicationRecord
  FREQUENCIES = { "monthly" => "Every month", "quarterly" => "Every quarter", "annual" => "Once per year" }.freeze
  BASES = TicketTaxReport::BASES
  REGISTER_NAME = "Sales tax at your register"
  DEFAULT_REMINDER_DAYS = 7
  REMINDER_DAYS = (1..60)
  # How many returns' reminder notes are kept.
  REMINDER_NOTES_KEPT = 48

  belongs_to :organization

  normalizes :tax_name, :agency_name, :account_number, with: ->(value) { value.to_s.squish.presence }
  normalizes :filing_url, with: ->(value) { value.to_s.strip.presence }

  validates :tax_name, presence: true, length: { maximum: 80 }, uniqueness: { scope: :organization_id }
  validates :agency_name, presence: { message: "is needed: enter who you pay this tax to" }, length: { maximum: 120 }
  validates :account_number, length: { maximum: 80 }
  validates :filing_url, length: { maximum: 500 }
  validates :frequency, inclusion: { in: FREQUENCIES.keys }
  validates :basis, inclusion: { in: BASES }
  validates :due_day, numericality: { only_integer: true, in: 1..31, message: "is a day of the month, 1 to 31" }
  validates :reminder_days_before, numericality: { only_integer: true, in: REMINDER_DAYS, message: "is a number of days, 1 to 60" }, allow_nil: true
  validate :filing_url_is_a_web_address
  validate :one_schedule_has_the_register

  before_validation { self.includes_register = true if register_only? }

  # The schedule that is only the register's sales tax.
  def register_only? = tax_name == REGISTER_NAME

  def reminder? = reminder_days_before.present?

  def frequency_label = FREQUENCIES.fetch(frequency)

  # "The 20th of the next month", in the words of how often.
  def due_words
    after = { "monthly" => "the next month", "quarterly" => "the month after the quarter ends", "annual" => "January" }.fetch(frequency)
    "The #{due_day.ordinalize} of #{after}"
  end

  # When the return for a period that ends on this day is due: the due day
  # in the month after, or that month's last day when it is shorter.
  def due_on(period_end)
    month = period_end.next_month.beginning_of_month
    month + ([ due_day, month.end_of_month.day ].min - 1)
  end

  def period_containing(date) = SalesTaxPeriod.containing(date, frequency)

  # Was this notice already sent for the return that starts on this day?
  def reminded?(period_start, kind) = reminders_sent.key?(reminder_key(period_start, kind))

  def note_reminder!(period_start, kind, on:)
    notes = reminders_sent.merge(reminder_key(period_start, kind) => on.iso8601)
    update_column(:reminders_sent, notes.sort.last(REMINDER_NOTES_KEPT).to_h)
  end

  private

  def reminder_key(period_start, kind) = "#{period_start.iso8601}:#{kind}"

  # Only a web address opens from the page: never a script or a file.
  def filing_url_is_a_web_address
    return if filing_url.blank?

    uri = URI.parse(filing_url) rescue nil
    return if uri.is_a?(URI::HTTP) && uri.host.present?

    errors.add(:filing_url, "is a web address that starts with https://")
  end

  def one_schedule_has_the_register
    return unless includes_register? && organization

    other = organization.sales_tax_schedules.where(includes_register: true).where.not(id: id).first
    errors.add(:includes_register, "is already part of #{other.tax_name}. Take it off there first") if other
  end
end
