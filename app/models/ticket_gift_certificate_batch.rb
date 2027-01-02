# frozen_string_literal: true

# Gift certificates issued together (the 1.7 plan, section 4): for a raffle,
# a sponsor's staff, or a thank-you, each worth the same amount or number
# of tickets, good for the same shows, and expiring the same day. How they
# went out is delivery: a printed sheet of eight, a list of codes, or an
# email to each person on a list.
#
# An apology's certificates (one for each order of a canceled or moved
# date, TicketGiftCertificates.issue_apologies!) are a batch too, with
# origin "apology" and the date they apologize for, so the next
# cancellation can say what the last one's certificates brought back.
#
# Its page says how many were used, what holders spent beyond them, and who
# came back (TicketGiftCertificateBatchStats).
class TicketGiftCertificateBatch < ApplicationRecord
  ORIGINS = %w[batch apology].freeze
  DELIVERIES = { "sheet" => "a printed sheet", "codes" => "a list of codes", "email" => "an email to each person" }.freeze
  MOST = 500

  belongs_to :organization
  belongs_to :issued_by, class_name: "User", optional: true
  belongs_to :ticket_listing, optional: true
  has_many :certificates, class_name: "TicketGiftCertificate", foreign_key: :ticket_gift_certificate_batch_id, dependent: :nullify, inverse_of: :batch

  validates :name, presence: true, length: { maximum: 200 }
  validates :origin, inclusion: { in: ORIGINS }
  validates :delivery, inclusion: { in: DELIVERIES.keys }
  validates :quantity, numericality: { only_integer: true, greater_than: 0, less_than_or_equal_to: MOST }

  def in_tickets? = !tickets_count.nil?

  # "2 tickets" or "$10.00": what each one is worth.
  def each_words
    in_tickets? ? "#{tickets_count} #{'ticket'.pluralize(tickets_count)}" : ActiveSupport::NumberHelper.number_to_currency(amount_cents / 100.0)
  end

  def delivery_words = DELIVERIES.fetch(delivery)

  # What they're good for, in words: every certificate in a batch has the
  # same scopes, so the first one says it.
  def good_for_words
    certificates.first&.good_for_words || "any show"
  end

  def terms_words
    expires_on ? "promotional, expires #{expires_on.strftime('%B %-d, %Y')}" : "promotional, never expires"
  end
end
