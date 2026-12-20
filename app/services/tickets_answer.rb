# frozen_string_literal: true

# Applies a production's answer to the Tickets question (Round 9 §3):
#
#   cocoscout  set the production up to sell here: its ticket types, who pays
#              the fees, when sales open; every upcoming date is listed; the
#              organization's box office opens if it wasn't yet.
#   elsewhere  the link where people buy. The site is read from the link and
#              becomes a ticket source, so Sold elsewhere and the financials
#              worksheet already have its row.
#   none       free, or not ticketed. The nudges stop.
#
# Switching away from CocoScout stops the dates selling; it's refused while
# any of them has sold tickets (close sales in Ticketing first).
class TicketsAnswer
  class Error < StandardError; end

  Result = Struct.new(:mode, :site, :listings, :needs_prices, keyword_init: true)

  # ticket_set: the production wizard's "Start from a ticket set": the set's
  # types are made as they are, in place of the rows.
  def self.apply!(production, mode:, url: nil, tiers: [], fee_mode: nil, schedule_mode: nil, opens_days_before: nil, ticket_set: nil, way: nil)
    case mode.to_s
    when "cocoscout" then sell_here!(production, tiers: tiers, fee_mode: fee_mode, schedule_mode: schedule_mode, opens_days_before: opens_days_before, ticket_set: ticket_set, way: way)
    when "elsewhere" then elsewhere!(production, url)
    when "none" then none!(production)
    else raise Error, "Pick where people get tickets."
    end
  end

  # way: "How are they priced?" (Pay what you can, Tim 2026-12-19):
  # { "pricing", "pwyc_minimum_on", "pwyc_minimum", "pwyc_quantity" }. Pay
  # what you can makes the one ticket in place of the rows.
  def self.sell_here!(production, tiers:, fee_mode:, schedule_mode:, opens_days_before:, ticket_set: nil, way: nil)
    organization = production.organization
    raise Error, "Selling tickets on CocoScout is part of Pro." unless organization.feature_available?(:ticketing)

    way = (way || {}).to_h.stringify_keys
    pwyc = nil
    if way["pricing"] == "pay_what_you_can"
      raise Error, "Your box office doesn't allow Pay what you can. Switch it on in Ticketing settings, Fees and taxes." unless TicketingProfile.for(organization).pwyc_enabled?

      pwyc, problem = ContractTicketsAnswer.way_from(tickets_pricing: "pay_what_you_can", pwyc_minimum_on: way["pwyc_minimum_on"],
                                                     pwyc_minimum: way["pwyc_minimum"], pwyc_quantity: way["pwyc_quantity"])
      raise Error, problem if problem

      tiers = []
      ticket_set = nil
    end

    setup = ProductionTicketing.for(production)
    attrs = { enabled: true }
    attrs[:fee_mode] = fee_mode if fee_mode.in?(TicketingProfile::FEE_MODES)
    attrs[:schedule_mode] = schedule_mode if schedule_mode.in?(ProductionTicketing::SCHEDULE_MODES)
    attrs[:opens_days_before] = opens_days_before.to_i if schedule_mode == "relative" && opens_days_before.to_i.positive?
    ticket_set = nil unless ticket_set && ticket_set.organization_id == organization.id && ticket_set.priced?
    rows = ticket_set ? [] : tier_rows(tiers)
    # Without prices yet (the production's Tickets tab sends them to Ticketing
    # for that), the setup is made but stays off until the prices are set.
    needs_prices = setup.ticket_tiers.active.none? && rows.empty? && ticket_set.nil? && pwyc.nil?
    attrs[:enabled] = false if needs_prices

    ProductionTicketing.transaction do
      setup.update!(attrs)
      if pwyc && setup.ticket_tiers.active.any?
        # Types already there (first setup made them): the way is switched,
        # never left at their fixed prices.
        PricingWay.switch!(setup, to: "pay_what_you_can") unless setup.ticket_tiers.active.pay_what_you_can.exists?
        setup.ticket_tiers.active.pay_what_you_can.first.update!(price_cents: pwyc[:minimum_cents], quantity: pwyc[:quantity])
      elsif pwyc
        setup.ticket_tiers.create!(name: TicketTier::PWYC_NAME, pricing: "pay_what_you_can", price_cents: pwyc[:minimum_cents], quantity: pwyc[:quantity],
                                   position: 0, sells_at: "everywhere")
      elsif setup.ticket_tiers.active.none?
        ticket_set ? ticket_set.start!(setup) : rows.each_with_index { |row, i| setup.ticket_tiers.create!(row.merge(position: i)) }
      end
      production.update!(tickets_mode: "cocoscout", tickets_url: nil)
      TicketingProfile.for(organization).update!(enabled: true) if setup.enabled?
    end
    return Result.new(mode: "cocoscout", needs_prices: true) if needs_prices

    ProductionTicketingSync.sync_all!(setup)
    ProductionTicketingDates.open_drafts!(setup) if FirstSetup.unfinished.exists?(production: production)
    ProductionTicketingDates.switch!(setup, on: true)
    result = ProductionTicketingDates.sync!(setup)
    # A set saved with its rows painted on the room's chart paints them here.
    ticket_set&.paint!(setup.reload)
    Result.new(mode: "cocoscout", listings: result)
  end

  # Ticket types and fees kept for a production that isn't selling yet, on
  # any plan (FirstSetup): its dates are drafts until sell_here!. Entered
  # again, they replace the ones before.
  def self.prepare!(production, tiers:, fee_mode: nil)
    rows = tier_rows(tiers)
    raise Error, "Add a ticket type with its price." if rows.empty?

    setup = ProductionTicketing.for(production)
    raise Error, "#{production.name} is already on sale. Change its tickets in Ticketing." if setup.enabled?

    ProductionTicketing.transaction do
      setup.update!(fee_mode: fee_mode.presence_in(TicketingProfile::FEE_MODES) || setup.fee_mode)
      setup.ticket_tiers.destroy_all
      rows.each_with_index { |row, i| setup.ticket_tiers.create!(row.merge(position: i)) }
      production.update!(tickets_mode: "cocoscout", tickets_url: nil)
      ProductionTicketingDates.draft!(setup)
    end
    setup
  end

  # A date's own answer (Show#tickets_mode), after it's saved: one sold
  # somewhere else or with no tickets leaves the production's CocoScout sales
  # (its unsold listing goes), one sold here joins them whatever its kind,
  # and one using the production's answer again goes by its event types
  # (ProductionTicketing#matching_shows).
  def self.apply_show!(show)
    setup = show.production&.production_ticketing
    ProductionTicketingDates.sync!(setup) if setup&.enabled?
  end

  def self.elsewhere!(production, url)
    site = TicketLink.recognize(url)
    raise Error, "Paste the link where people buy tickets." unless site

    stop_selling_here!(production)
    organization = production.organization
    source = organization.ticket_sources.find_by("LOWER(name) = ?", site[:name].downcase) ||
             organization.ticket_sources.create!(name: site[:name], position: organization.ticket_sources.count)
    source.restore! if source.archived?
    production.update!(tickets_mode: "elsewhere", tickets_url: site[:url])
    Result.new(mode: "elsewhere", site: site[:name])
  end

  def self.none!(production)
    stop_selling_here!(production)
    production.update!(tickets_mode: "none", tickets_url: nil)
    Result.new(mode: "none")
  end

  # Leaving CocoScout: the dates stop selling, unless people already hold tickets.
  def self.stop_selling_here!(production)
    setup = production.production_ticketing
    return unless setup&.enabled?

    if TicketOrder.paid_like.where(ticket_listing_id: setup.listings.select(:id)).exists?
      raise Error, "#{production.name} sells tickets on CocoScout and some are sold. Close its sales in Ticketing first."
    end

    setup.update!(enabled: false)
    ProductionTicketingDates.switch!(setup, on: false)
  end
  private_class_method :stop_selling_here!

  # [{ "name" => "General", "price" => "20", "seats" => "60" }] → attributes.
  def self.tier_rows(tiers)
    Array(tiers).map { |row| row.respond_to?(:to_h) ? row.to_h.stringify_keys : {} }.filter_map do |row|
      name = row["name"].to_s.squish
      cents = dollars_to_cents(row["price"])
      next if name.blank? || cents.nil?

      { name: name, price_cents: cents, quantity: row["seats"].to_s.strip.presence&.to_i }
    end
  end
  private_class_method :tier_rows

  def self.dollars_to_cents(text)
    cleaned = text.to_s.delete("$,").strip
    cleaned.empty? ? nil : (BigDecimal(cleaned) * 100).round.to_i
  rescue ArgumentError
    nil
  end
  private_class_method :dollars_to_cents
end
