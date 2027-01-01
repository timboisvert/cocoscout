# frozen_string_literal: true

# A thank-you for donors (the 1.7 plan, section 4): a gift certificate for
# a donation of floor_cents or more, in an amount or in tickets, set in
# Donations settings. A donor gets the thank-you for the highest floor
# their donation reaches (DonationThanks). A thank-you comes with a
# donation, so it never expires.
class DonationThankYou < ApplicationRecord
  belongs_to :organization

  validates :floor_cents, numericality: { only_integer: true, greater_than: 0 },
                          uniqueness: { scope: :organization_id, message: "already has a thank-you. Change that one." }
  validates :amount_cents, numericality: { only_integer: true, greater_than: 0 }, unless: :in_tickets?
  validates :tickets_count, numericality: { only_integer: true, greater_than: 0, less_than_or_equal_to: 20 }, allow_nil: true
  validate :worth_less_than_the_donation

  before_validation { self.amount_cents = 0 if in_tickets? }

  scope :by_floor, -> { order(:floor_cents) }

  def in_tickets? = !tickets_count.nil?

  # "A $10.00 gift certificate" or "Two tickets to any show".
  def what_words
    if in_tickets?
      "#{DonationThanks::NUMBER_WORDS.fetch(tickets_count, tickets_count).to_s.upcase_first} #{'ticket'.pluralize(tickets_count)} to any show"
    else
      "A #{ActiveSupport::NumberHelper.number_to_currency(amount_cents / 100.0)} gift certificate"
    end
  end

  private

  def worth_less_than_the_donation
    return if in_tickets? || amount_cents.to_i < floor_cents.to_i

    errors.add(:base, "A thank-you has to be worth less than the donation it's for.")
  end
end
