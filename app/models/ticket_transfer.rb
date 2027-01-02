# frozen_string_literal: true

# One ticket going from the person who purchased it to someone else (1.7
# plan §6): a buyer transferring a ticket from their order page, a manager
# doing it for them, or a gift sent at checkout. The ticket got a new code
# (new_code) and the one it had (old_code) stopped working; the scanner
# reads old_code here to say where the ticket went. The order, the money,
# and any refund stay with the buyer.
#
# token names the page of whoever received it. Everything one person
# received in one go (a gift of four tickets) shares a token, so it is one
# page and one email.
class TicketTransfer < ApplicationRecord
  KINDS = %w[transfer gift].freeze

  belongs_to :organization
  # The ticket as it was transferred. Moved to another date since, the
  # ticket that replaced it carries this transfer (held_tickets).
  belongs_to :ticket
  belongs_to :ticket_order
  belongs_to :patron, optional: true
  # The manager who transferred it for the buyer, when one did.
  belongs_to :transferred_by, class_name: "User", optional: true
  belongs_to :taken_back_by, class_name: "User", optional: true

  has_many :held_tickets, class_name: "Ticket", inverse_of: :transfer, dependent: :nullify

  normalizes :to_email, with: ->(email) { email.to_s.strip.downcase }

  validates :kind, inclusion: { in: KINDS }
  validates :to_name, :token, :old_code, :new_code, presence: true
  validates :to_email, format: { with: URI::MailTo::EMAIL_REGEXP }

  # Still with whoever received it: not taken back by a manager.
  scope :live, -> { where(taken_back_at: nil) }
  scope :sent, -> { where.not(sent_at: nil) }
  # A gift whose day to arrive has come.
  scope :due, ->(at = Time.current) { live.where(sent_at: nil).where("ticket_transfers.send_at IS NULL OR ticket_transfers.send_at <= ?", at) }

  def gift? = kind == "gift"

  def live? = taken_back_at.nil?

  # The ticket that gets its holder in today: the one transferred, or the
  # one that replaced it on another date. nil once it was refunded,
  # canceled, or taken back.
  def current_ticket
    held_tickets.find { |held| Ticket::SOLD_STATUSES.include?(held.status) }
  end

  # "December 30", as the order page and the scanner say it.
  def day_words = created_at.strftime("%B %-d")

  def self.new_token = SecureRandom.urlsafe_base64(18)
end
