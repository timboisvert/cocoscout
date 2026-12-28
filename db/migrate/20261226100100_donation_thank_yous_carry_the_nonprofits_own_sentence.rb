# frozen_string_literal: true

# The tax sentence in a donation's thank-you is worded for the kind of
# nonprofit the organization says it is (NonprofitStatus#receipt_sentence),
# so the two thank-you templates carry it as one variable, {{tax_sentence}},
# in place of words that only fit a 501(c)(3). The words are changed where
# they stand, so a template someone edited keeps its edits. Runs no app code.
class DonationThankYousCarryTheNonprofitsOwnSentence < ActiveRecord::Migration[8.1]
  KEYS = %w[ticket_donation_thank_you ticket_donation_with_tickets].freeze
  OLD = "{{legal_name}} is a 501(c)(3) organization{{ein_words}}. No goods or services were provided in exchange for this donation."
  NEW = "{{tax_sentence}}"

  def up = swap(OLD, NEW)
  def down = swap(NEW, OLD)

  private

  def swap(from, to)
    keys = KEYS.map { |key| connection.quote(key) }.join(", ")
    execute "UPDATE content_templates SET body = replace(body, #{connection.quote(from)}, #{connection.quote(to)}) WHERE key IN (#{keys}) AND body IS NOT NULL"
  end
end
