# frozen_string_literal: true

# What a ticket order costs and where every cent goes.
#
# CocoScout keeps 50¢ per paid ticket. Card processing (2.9% + 30¢) passes
# through at cost, charged once per ORDER, so a pair costs less per ticket
# than a single. One switch decides who covers both:
#
#   buyer pays fees  — the total is grossed up so the theater nets exactly the
#                      ticket price: one $20 ticket → buyer pays $21.42.
#   theater absorbs  — the buyer pays the ticket price; the theater nets it
#                      less our 50¢ and processing: $20 → $18.62.
#
# Tax added on top is part of what's charged (and what Stripe's 2.9% is taken
# on) but belongs to the theater, who remits it. Cash at the door and comps
# carry no fees at all. All integer cents; no floats touch money.
#
# A card tapped on the door phone (Tap to Pay, Stripe Terminal) is an
# in-person charge at Stripe's in-person rate: 2.7% + 5¢, plus 10¢ for each
# Tap to Pay authorization — 2.7% + 15¢ a charge. Same 50¢ to us, same fee
# switch; only the processing changes (in_person: true).
class TicketPricing
  PLATFORM_FEE_CENTS = 50
  PROCESSING_PER_MILLE = 29 # 2.9%
  PROCESSING_FIXED_CENTS = 30
  IN_PERSON_PER_MILLE = 27 # 2.7%
  IN_PERSON_FIXED_CENTS = 15 # 5¢ + 10¢ a Tap to Pay authorization

  Quote = Data.define(:subtotal_cents, :discount_cents, :tax_cents, :platform_fee_cents,
                      :processing_cents, :buyer_fee_cents, :total_cents, :org_net_cents, :paid_ticket_count)

  # items: one hash per ticket — { price_cents:, discount_cents:, tax_cents: },
  # where tax_cents is tax ADDED on top (tax included in a price is already
  # inside price_cents). A product bought with the tickets is an item with
  # platform_fee: false: our 50¢ is per paid ticket, and processing is per
  # order, so a product only adds its price, its tax and the 2.9% on them.
  # platform_fee_cents: our fee per paid item, when it isn't a ticket's 50¢
  # (a course registration on the Producer plan, CoursePricing).
  def self.quote(items:, fee_mode:, money_path: "cocoscout", in_person: false, platform_fee_cents: PLATFORM_FEE_CENTS)
    subtotal = items.sum { |i| i[:price_cents].to_i }
    discount = items.sum { |i| i[:discount_cents].to_i }
    tax = items.sum { |i| i[:tax_cents].to_i }
    paid = items.count { |i| i[:platform_fee] != false && i[:price_cents].to_i - i[:discount_cents].to_i > 0 }
    base = subtotal - discount + tax

    if money_path != "cocoscout" || base.zero?
      return Quote.new(subtotal_cents: subtotal, discount_cents: discount, tax_cents: tax, platform_fee_cents: 0,
                       processing_cents: 0, buyer_fee_cents: 0, total_cents: base, org_net_cents: base,
                       paid_ticket_count: paid)
    end

    platform = platform_fee_cents * paid
    total = fee_mode == "buyer" ? gross_up(base + platform, in_person: in_person) : base
    processing = processing_cents(total, in_person: in_person)

    Quote.new(subtotal_cents: subtotal, discount_cents: discount, tax_cents: tax, platform_fee_cents: platform,
              processing_cents: processing, buyer_fee_cents: total - base, total_cents: total,
              org_net_cents: total - processing - platform, paid_ticket_count: paid)
  end

  # Cents shared across parts in proportion to their weights, the leftover
  # cents going to the largest remainders, so the parts always add up: how a
  # purchase's processing and buyer-paid fees land on each show's order.
  def self.share(cents, weights)
    return [] if weights.empty?

    total = weights.sum
    return [ cents ] + Array.new(weights.size - 1, 0) if total.zero?

    exact = weights.map { |weight| Rational(cents * weight, total) }
    parts = exact.map(&:floor)
    order = exact.each_with_index.sort_by { |value, index| [ -(value - value.floor), index ] }.map(&:last)
    order.first(cents - parts.sum).each { |index| parts[index] += 1 }
    parts
  end

  # Stripe's cut of a charge, rounded half up.
  def self.processing_cents(total_cents, in_person: false)
    per_mille, fixed = rate(in_person: in_person)
    ((total_cents * per_mille) + 500) / 1000 + fixed
  end

  # The smallest charge that leaves exactly `needed` after processing.
  # (total − processing) climbs by 0 or 1 cent per cent of total, so the first
  # total that reaches `needed` hits it exactly.
  def self.gross_up(needed_cents, in_person: false)
    per_mille, fixed = rate(in_person: in_person)
    total = (((needed_cents + fixed) * 1000) / (1000 - per_mille)) - 2
    total += 1 while total - processing_cents(total, in_person: in_person) < needed_cents
    total
  end

  # [per mille, fixed cents] of the processing: online, or tapped in person.
  def self.rate(in_person: false)
    in_person ? [ IN_PERSON_PER_MILLE, IN_PERSON_FIXED_CENTS ] : [ PROCESSING_PER_MILLE, PROCESSING_FIXED_CENTS ]
  end

  # What one ticket of a tier really costs a buyer: fees in, and tax in too
  # when it's added on top — the one number every page shows. A bigger order
  # can only cost less per ticket (processing's 30¢ is charged once), so the
  # total at checkout is never more than the prices added up. (The FTC rule
  # requires fees in the price; including tax as well means no surprise.)
  # A type that admits several people (a 4-pack) is priced as its tickets
  # together: 50¢ for each person, processing once.
  # The price a type sells at on this date right now (advanced ticketing
  # §7c): the list price, moved by the first pricing rule that matches,
  # within the type's floor and ceiling. Tickets keep the price they were
  # held at, so a flip never moves a checkout under way. Comps, groups,
  # subscriptions and passes never read this.
  def self.current_price_cents(listing, tier, at: Time.current)
    # Pricing rules never move a Pay what you can minimum: there is no list price.
    return tier.price_cents if tier.pay_what_you_can?

    rule = rule_for(listing, tier, at: at)
    return tier.price_cents unless rule

    cents = rule.apply(tier.price_cents)
    cents = [ cents, tier.price_floor_cents ].max if tier.price_floor_cents
    cents = [ cents, tier.price_ceiling_cents ].min if tier.price_ceiling_cents
    cents
  end

  # Why a type costs what it does on a date right now, for the box office:
  # the rule (by its place in the list) and a floor or ceiling that held it.
  # numbers: { rule id => its number on the page }, which counts rules that
  # are turned off too.
  def self.reason(listing, tier, at: Time.current, numbers: nil)
    rule = rule_for(listing, tier, at: at)
    return "List price" unless rule

    money = ->(cents) { ActiveSupport::NumberHelper.number_to_currency(cents / 100.0) }
    words = "Rule #{numbers&.fetch(rule.id, nil) || listing.price_rules.index(rule) + 1}#{": #{rule.name}" if rule.name.present?}"
    moved = rule.apply(tier.price_cents)
    words += ", held at its floor of #{money.call(tier.price_floor_cents)}" if tier.price_floor_cents && moved < tier.price_floor_cents
    words += ", held at its ceiling of #{money.call(tier.price_ceiling_cents)}" if tier.price_ceiling_cents && moved > tier.price_ceiling_cents
    words
  end

  def self.rule_for(listing, tier, at: Time.current)
    listing.price_rules.find { |rule| rule.covers?(tier) && rule.matches?(listing, at: at) }
  end

  def self.all_in_price_cents(listing, tier, off: 0)
    # Pay what you can: the amount chosen holds everything, so the least a
    # ticket costs is its minimum (Tim, 2026-12-19).
    return tier.price_cents if tier.pay_what_you_can?

    items = tier.seat_prices(current_price_cents(listing, tier)).zip(tier.seat_prices(off)).map do |cents, seat_off|
      { price_cents: cents, discount_cents: seat_off, tax_cents: TaxCalculator.for_ticket(listing, tier.base_tier, cents - seat_off).added_cents }
    end
    quote(items: items, fee_mode: listing.effective_fee_mode).total_cents
  end

  # What a party of `people` pays, all in, for a table that sells whole for
  # one price (Ticketing::Tables): the table's price shared across their
  # tickets, each ticket with its own fee and tax.
  def self.all_in_table_cents(listing, tier, people)
    items = TicketTier.split(current_price_cents(listing, tier), people).map do |cents|
      { price_cents: cents, discount_cents: 0, tax_cents: TaxCalculator.for_ticket(listing, tier.base_tier, cents).added_cents }
    end
    quote(items: items, fee_mode: listing.effective_fee_mode).total_cents
  end

  # The price a ticket type is shown at before anyone picks it: the all-in
  # price, or the ticket's own price when the box office shows prices before
  # taxes and fees (the page then names what's added: "+ taxes & fees").
  # off: what a discount code takes off one of them (the picker shows the
  # price with the code beside the price without it).
  def self.shown_price_cents(listing, tier, off: 0)
    return tier.price_cents if tier.pay_what_you_can?

    listing.prices_before_extras? ? current_price_cents(listing, tier) - off : all_in_price_cents(listing, tier, off: off)
  end

  # The tax added on top of one ticket type (0 when tax is inside the price).
  def self.added_tax_cents(listing, tier, off: 0)
    tier.seat_prices(current_price_cents(listing, tier)).zip(tier.seat_prices(off)).sum { |cents, seat_off| TaxCalculator.for_ticket(listing, tier.base_tier, cents - seat_off).added_cents }
  end

  # What one product really adds for a buyer, fees and tax in, by the same
  # rule: shown on its own it can only overstate what it adds to an order
  # (processing's 30¢ is already in the tickets' price), never understate.
  def self.all_in_product_price_cents(listing, offer)
    tax = TaxCalculator.for_product(listing, offer, offer.price_cents).added_cents
    quote(items: [ { price_cents: offer.price_cents, discount_cents: 0, tax_cents: tax, platform_fee: false } ],
          fee_mode: listing.effective_fee_mode).total_cents
  end
end
