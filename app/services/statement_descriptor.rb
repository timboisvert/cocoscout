# frozen_string_literal: true

# The organization's name on a buyer's card statement. Every buyer's card is
# charged on CocoScout's own Stripe account, so on its own the statement says
# only COCOSCOUT, which a buyer can fail to recognize (Stars & Garters' first
# dispute, 2026-12-14: a "fraudulent" claim on a ticket scanned at the venue).
# Stripe adds a suffix to the account's shortened descriptor on card
# payments, so the statement reads "COCOSCOUT* STARS GARTE".
#
# Stripe's rules (docs.stripe.com/get-started/account/statement-descriptors,
# read 2026-12-14): the whole descriptor is at most 22 characters, counting
# the "* " Stripe puts between the two; Latin characters only, none of
# < > \ ' " *; and the suffix has at least one letter. Card payments only:
# a bank debit shows the account's own descriptor.
#
# Every charge taken from a buyer for an organization sends it (tickets,
# multi-show passes, memberships, donations, course seats, invoices, contract
# payments, and Tap to Pay while working the door). CocoScout's own charges
# to an organization (Pro, usage bills, email credits, balance top-ups,
# payout funding) send none, so they read COCOSCOUT.
class StatementDescriptor
  # The account's shortened descriptor (Stripe Dashboard → Settings →
  # Business → Public details). When it changes, change this: it sets how
  # much of the organization's name fits.
  PREFIX = "COCOSCOUT"
  LIMIT = 22
  ROOM = LIMIT - PREFIX.length - "* ".length

  # Removed outright, so "Tim's" reads TIMS, not TIM S.
  QUOTES = "'\"`´‘’‚‛“”„‟ʼ"

  # What to merge into a PaymentIntent's parameters (or a Checkout Session's
  # payment_intent_data): the suffix, or nothing when the name has no letter
  # to print.
  def self.params_for(organization)
    suffix = suffix_for(organization)
    suffix ? { statement_descriptor_suffix: suffix } : {}
  end

  def self.suffix_for(organization)
    suffix(organization&.name)
  end

  # "Stars & Garters" → "STARS GARTE"; "The Second City" → "SECOND CITY".
  def self.suffix(name)
    words = clean(name).split
    # A leading "The" is the first thing to go when the name doesn't fit.
    words.shift if words.first == "THE" && words.size > 1 && words.join(" ").length > ROOM
    text = words.join(" ").first(ROOM).rstrip
    text.match?(/[A-Z]/) ? text : nil
  end

  # The whole line, as the buyer's statement shows it.
  def self.statement(name)
    text = suffix(name)
    text ? "#{PREFIX}* #{text}" : PREFIX
  end

  # Capital letters, digits, and single spaces: accents come off ("Café"
  # reads CAFE), quotes go, and anything else ("&", "-", ".") is a space.
  def self.clean(name)
    text = name.to_s.scrub(" ").delete(QUOTES)
    ActiveSupport::Inflector.transliterate(text, " ").upcase.gsub(/[^A-Z0-9]+/, " ").squish
  end
end
