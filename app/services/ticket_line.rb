# frozen_string_literal: true

# The small line beside the price of emails (Tim, 2026-12-06: so producers
# "understand in that moment in small ways why it's a good value"): one of
# the organization's own shows, and what one ticket to it costs. Always its
# own number: the lowest ticket price on sale now for one of its shows, at
# its own box office or at the organization that sells them under a
# contract. With no show on sale, there is no line.
class TicketLine
  Line = Struct.new(:name, :price_cents, keyword_init: true) do
    # How many emails one ticket pays for, at what 1,000 cost this organization.
    def emails(pack_price_cents)
      (price_cents * FollowerEmailBlock::EMAILS / pack_price_cents.to_f).floor
    end
  end

  def self.for(organization)
    return nil unless organization

    listings = organization.ticket_listings.on_sale_now.includes(:ticket_tiers, :show, production: :production_ticketing).to_a
    profile = organization.ticketing_profile
    listings += ContractTicketPage.listings(profile).select { |listing| listing.status == "on_sale" } if profile
    best = nil
    listings.each do |listing|
      next if listing.show && listing.show.date_and_time < Time.current

      price = listing.ticket_tiers.select { |tier| tier.archived_at.nil? && tier.price_cents.positive? && !tier.unlisted? }.map(&:price_cents).min
      best = [ price, listing ] if price && (best.nil? || price < best.first)
    end
    best && Line.new(name: best.last.display_title, price_cents: best.first)
  end

  # "One ticket to The Magic Toybox is $20, the price of 2,000 emails."
  def self.words(organization)
    line = self.for(organization)
    return nil unless line

    emails = line.emails(FollowerEmailBlock.price_cents_for(organization))
    return nil unless emails.positive?

    price = ActiveSupport::NumberHelper.number_to_currency(line.price_cents / 100.0, precision: (line.price_cents % 100).zero? ? 0 : 2)
    "One ticket to #{line.name} is #{price}, the price of #{ActiveSupport::NumberHelper.number_to_delimited(emails)} emails."
  end
end
