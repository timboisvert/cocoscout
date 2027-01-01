# frozen_string_literal: true

# Thank-yous for donors (the 1.7 plan, section 4): a gift certificate for a
# donor, by the size of the donation, set in Donations settings
# (DonationThankYou). A donor gets the thank-you for the highest amount
# their donation reaches, unless they skipped it to deduct the whole
# donation (TicketDonation#thank_you_declined). The certificate never
# expires, is emailed to the donor, and waits for them by their email; its
# value is kept on the donation, and the receipt states it
# (TicketDonation#tax_sentence).
class DonationThanks
  NUMBER_WORDS = { 1 => "one", 2 => "two", 3 => "three", 4 => "four", 5 => "five", 6 => "six", 7 => "seven", 8 => "eight", 9 => "nine", 10 => "ten" }.freeze

  def self.enabled?(organization)
    TicketingProfile.for(organization).donation_thanks_enabled? && organization.donation_thank_yous.exists?
  end

  # The thank-you a donation of this size gets, or nil.
  def self.for_amount(organization, amount_cents)
    return nil unless enabled?(organization)

    organization.donation_thank_yous.where(floor_cents: ..amount_cents.to_i).order(floor_cents: :desc).first
  end

  # What it's worth, for the receipt: its amount, or its tickets at today's
  # prices.
  def self.value_cents(organization, thank_you)
    thank_you.in_tickets? ? TicketGiftCertificateIssuing.ticket_value_cents(organization, thank_you.tickets_count) : thank_you.amount_cents
  end

  # "a $10.00 gift certificate" or "two tickets": what the receipt calls it.
  def self.received_words(thank_you)
    return "a #{ActiveSupport::NumberHelper.number_to_currency(thank_you.amount_cents / 100.0)} gift certificate" unless thank_you.in_tickets?

    count = thank_you.tickets_count
    "#{NUMBER_WORDS.fetch(count, count)} #{'ticket'.pluralize(count)}"
  end

  # The donation was paid: issue its thank-you. Never for goods and
  # services, a grant, or a donor with no email to send it to. Idempotent.
  def self.issue!(donation)
    return nil if donation.thank_you_declined? || donation.donor_email.blank? || donation.channel.in?(%w[in_kind grant])
    return nil if donation.thank_you_value_cents.positive?

    thank_you = for_amount(donation.organization, donation.amount_cents)
    return nil unless thank_you

    value = value_cents(donation.organization, thank_you)
    certificate = TicketGiftCertificateIssuing.issue_for_donation!(donation, thank_you, stated_value_cents: value)
    donation.update_columns(thank_you_value_cents: value, thank_you_words: received_words(thank_you))
    certificate
  rescue TicketGiftCertificateIssuing::Error => e
    Rails.logger.error("[DonationThanks] donation #{donation.id}: #{e.message}")
    nil
  end

  # "Thank you for your donation of $250.00. You received two tickets worth
  # $44.00 in return, so $206.00 of your donation may be tax-deductible."
  # The sample on Donations settings, and the words a receipt carries.
  def self.receipt_words(amount_cents, words, value_cents)
    money = ->(cents) { ActiveSupport::NumberHelper.number_to_currency(cents / 100.0) }
    "You received #{words} worth #{money.call(value_cents)} in return, so #{money.call([ amount_cents - value_cents, 0 ].max)} of your donation may be tax-deductible."
  end
end
