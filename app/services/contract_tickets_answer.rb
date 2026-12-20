# frozen_string_literal: true

# A contract's Tickets step is one question, "Where do people get tickets for
# these nights?", with four answers (Tim, 2026-11-29):
#
#   cocoscout   we sell them on CocoScout: tiers, codes, and whether sales
#               open when the contract takes effect
#   elsewhere   we sell them somewhere else: one link, optional
#   contractor  the contractor sells them: one link, optional
#   none        no tickets
#
# The contract still stores what it always has, so nothing is migrated and
# every reader (the settlement, TicketListingSync, the contract page) keeps
# working: who sells (payment_config["who_sells_tickets"]: "org",
# "contractor", or nil), the contractor's link
# (payment_config["contractor_tickets_url"]), and the ticketing hash (tiers,
# discounts, "cocoscout": on_sale / setup_only / none, "tickets_url"). This
# reads the one answer out of those and writes it back into them, for the
# wizard and the amend flow alike.
#
# "cocoscout" is only an answer while ticketing is enabled for the
# organization (its box office is on): a contract never switches the box
# office on by itself (Tim, 2026-11-30).
#
# A contract's nights are priced one way (Pay what you can, Tim
# 2026-12-19): its ticket tiers and codes, or Pay what you can, one ticket
# with an optional minimum and how many to sell. Stored beside the tiers in
# the ticketing hash ("pricing", "minimum" in dollars, "quantity"); a hash
# with no "pricing" is fixed price.
class ContractTicketsAnswer
  ANSWERS = %w[cocoscout elsewhere contractor none].freeze

  attr_reader :answer, :url, :tiers, :discounts, :open_sales, :pricing, :minimum_cents, :quantity, :way_problem

  # What the stored data says. who: the stored seller ("org", "contractor",
  # nil); answered: whether the question has been answered at all (a brand
  # new draft hasn't); ticketing: the ticketing hash; contractor_url: the
  # link kept beside the deal when the contractor sells.
  def self.read(who:, answered:, ticketing:, contractor_url:, organization:)
    ticketing ||= {}
    answer = if !answered then nil
    elsif who == "contractor" then "contractor"
    elsif who != "org" then "none"
    elsif mode_of(ticketing) == "none" then "elsewhere"
    else "cocoscout"
    end
    # "On CocoScout" stops being an answer when ticketing isn't enabled: it
    # has to be chosen again from what's offered.
    answer = nil if answer == "cocoscout" && !organization&.ticketing_enabled?

    new(answer: answer,
        url: (answer == "contractor" ? contractor_url : ticketing["tickets_url"]).presence,
        tiers: Array(ticketing["tiers"]), discounts: Contract.ticketing_discounts(ticketing),
        open_sales: mode_of(ticketing) != "setup_only", **way_of(ticketing))
  end

  # How a ticketing hash prices its nights.
  def self.way_of(ticketing)
    return { pricing: "fixed", minimum_cents: 0, quantity: nil } unless ticketing["pricing"] == "pay_what_you_can"

    { pricing: "pay_what_you_can", minimum_cents: (ticketing["minimum"].to_d * 100).round.to_i,
      quantity: ticketing["quantity"].to_s.strip.presence&.to_i }
  end

  # The step's "How are they priced?" fields: tickets_pricing, and for Pay
  # what you can pwyc_minimum_on, pwyc_minimum, and pwyc_quantity.
  def self.way_from(raw)
    raw ||= {}
    return [ { pricing: "fixed", minimum_cents: 0, quantity: nil }, nil ] unless raw[:tickets_pricing] == "pay_what_you_can"

    minimum = 0
    problem = nil
    if raw[:pwyc_minimum_on] == "1"
      minimum = PricingOptions.cents_from(raw[:pwyc_minimum])
      problem = "Enter a minimum amount of at least $1.00, or turn off the minimum." if minimum.nil? || minimum < TicketTier::PWYC_LEAST_PAID_CENTS
    end
    quantity = raw[:pwyc_quantity].to_s.strip.presence
    problem ||= "Enter how many tickets to sell, or leave it empty for as many as the room holds." if quantity && quantity.to_i < 1
    [ { pricing: "pay_what_you_can", minimum_cents: minimum.to_i, quantity: quantity&.to_i }, problem ]
  end

  # What the form sent. ticketing_json is the step's hidden field (tiers and
  # discounts); url is the link under the chosen answer.
  def self.from_params(answer:, url:, ticketing_json:, open_sales:, way: nil)
    parsed = ticketing_json.present? ? (JSON.parse(ticketing_json) rescue {}) : {}
    parsed = {} unless parsed.is_a?(Hash)
    priced, problem = way_from(way)
    new(answer: answer.to_s.presence_in(ANSWERS), url: TicketLink.recognize(url)&.dig(:url),
        tiers: Array(parsed["tiers"]), discounts: Contract.ticketing_discounts(parsed),
        open_sales: ActiveModel::Type::Boolean.new.cast(open_sales) == true, way_problem: problem, **priced)
  end

  # The step's stored answer to where the nights are, as older contracts
  # also wrote it (a "list on CocoScout" switch meant set up, sales closed).
  def self.mode_of(ticketing)
    mode = ticketing["cocoscout"].to_s
    return mode if Contract::COCOSCOUT_TICKETING_MODES.include?(mode)

    ActiveModel::Type::Boolean.new.cast(ticketing["list_on_cocoscout"]) ? "setup_only" : "none"
  end

  # The box office's comp rule for the people on a contract, in a few
  # words: "none", or "4 per show, and they can request more". Set in
  # Ticketing (the box office, then the production, then the date), never on
  # the contract; the Tickets step only shows it.
  def self.contract_comps_words(organization)
    rule = TicketingProfile.for(organization)
    side = rule.comp_side(:contract)
    return "none" if rule.comps_enabled == false || !side.issues

    how = { "fixed" => "#{side.count} per show", "day" => "#{side.count} per day" }.fetch(side.limit, "as many as they like")
    side.limited? && side.requests ? "#{how}, and they can request more" : how
  end

  def initialize(answer:, url:, tiers:, discounts:, open_sales:, pricing: "fixed", minimum_cents: 0, quantity: nil, way_problem: nil)
    @answer = answer
    @url = url
    @tiers = tiers
    @discounts = discounts
    @open_sales = open_sales
    @pricing = pricing
    @minimum_cents = minimum_cents
    @quantity = quantity
    @way_problem = way_problem
  end

  def answered? = answer.present?
  def cocoscout? = answer == "cocoscout"
  def pay_what_you_can? = cocoscout? && pricing == "pay_what_you_can"

  # "Pay what you can, minimum $10.00", or "Pay what you can, any amount".
  def way_words
    return nil unless pay_what_you_can?

    minimum_cents.positive? ? "#{TicketTier::PWYC_NAME}, minimum #{ActiveSupport::NumberHelper.number_to_currency(minimum_cents / 100.0)}" : "#{TicketTier::PWYC_NAME}, any amount"
  end

  # The answers this organization can give: "On CocoScout" only while
  # ticketing is enabled.
  def self.offered(organization)
    organization&.ticketing_enabled? ? ANSWERS : ANSWERS - [ "cocoscout" ]
  end

  # Why the step can't continue, or nil when it can.
  def problem(organization)
    return "Choose where people get tickets for these nights." unless answered?
    return "Ticketing isn't enabled for #{organization.name}, so these nights can't be sold on CocoScout." unless self.class.offered(organization).include?(answer)
    if pay_what_you_can?
      return "Your box office doesn't allow Pay what you can. Switch it on in Ticketing settings, Fees and taxes." unless TicketingProfile.for(organization).pwyc_enabled?
      return way_problem if way_problem

      return nil
    end
    return "Add at least one ticket tier to sell these nights on CocoScout." if cocoscout? && organization.contracts_require_tickets? && named_tiers.empty?

    nil
  end

  # Who sells, as the deal stores it.
  def who_sells
    case answer
    when "cocoscout", "elsewhere" then "org"
    when "contractor" then "contractor"
    end
  end

  # The contractor's own link, kept beside the deal only while they sell.
  def contractor_url
    url if answer == "contractor"
  end

  # The ticketing hash. Tiers and codes are kept only on CocoScout, where
  # they are used; with nothing to sell yet, sales can't open.
  def ticketing
    if pay_what_you_can?
      # The tiers are kept, for the step to show again if it goes back to a
      # fixed price; the codes go, since they never change these prices.
      { "tiers" => tiers, "discounts" => [], "discount" => {}, "cocoscout" => (open_sales ? "on_sale" : "setup_only"), "list_on_cocoscout" => true,
        "pricing" => "pay_what_you_can", "minimum" => format("%.2f", minimum_cents / 100.0), "quantity" => quantity }.compact
    elsif cocoscout?
      mode = open_sales && named_tiers.any? ? "on_sale" : "setup_only"
      { "tiers" => tiers, "discounts" => discounts, "discount" => discounts.first || {},
        "cocoscout" => mode, "list_on_cocoscout" => true }
    else
      { "tiers" => [], "discounts" => [], "discount" => {}, "cocoscout" => "none", "list_on_cocoscout" => false,
        "tickets_url" => (url if answer == "elsewhere") }.compact
    end
  end

  # The answer in words, after "Tickets:" on Financials and Review.
  def line(contractor_name)
    case answer
    when "cocoscout" then "on CocoScout. We sell them and hold the ticket money."
    when "elsewhere" then "we sell them somewhere else, and hold the ticket money."
    when "contractor" then "#{contractor_name.presence || 'the contractor'} sells them."
    when "none" then "no tickets on this contract."
    else "not chosen yet."
    end
  end

  # The same answer merged into a deal's stored config.
  def merge_into(payment_config)
    payment_config.merge("who_sells_tickets" => who_sells, "contractor_tickets_url" => contractor_url)
  end

  private

  def named_tiers
    tiers.select { |tier| tier.is_a?(Hash) && tier["name"].to_s.strip.present? }
  end
end
