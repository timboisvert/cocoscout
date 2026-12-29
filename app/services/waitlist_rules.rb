# frozen_string_literal: true

# A date's waitlist rules (Tim, 2026-12-29): whether a sold out date takes
# names, how seats that come back are handed out, and how long an offer is
# held. Set for the Box office; a production can override them, and a date
# can override its production (each keeps its own in waitlist_rules, empty
# while it uses the ones above).
#
#   order     the first party the seats fit is offered them, then the next
#   everyone  everyone waiting is emailed that seats are back; the first to
#             check out has them
#   hand      the box office is notified and offers them to a party it chooses
class WaitlistRules
  WAYS = {
    "order" => [ "Offer them in order", "The first party the seats fit is emailed a checkout held for them. If they don't purchase in time, the next party is offered them." ],
    "everyone" => [ "Email everyone waiting", "Everyone on the waitlist is emailed that seats are back, and the first to check out has them." ],
    "hand" => [ "I choose who gets them", "You are notified that seats came back, and you offer them to a party from the date's Waitlist page." ]
  }.freeze
  HOLDS = { 30 => "30 minutes", 120 => "2 hours", 720 => "12 hours", 1440 => "24 hours" }.freeze
  DEFAULT_HOLD = 30

  attr_reader :enabled, :way, :hold_minutes, :source

  # source: :listing, :production, or :box_office, whichever set them.
  def self.for(listing)
    setup = listing.production_ticketing
    if listing.waitlist_rules.present? then new(listing.waitlist_rules, :listing)
    elsif setup&.waitlist_rules.present? then new(setup.waitlist_rules, :production)
    else for_organization(listing.organization)
    end
  end

  def self.for_production(setup)
    setup.waitlist_rules.present? ? new(setup.waitlist_rules, :production) : for_organization(setup.organization)
  end

  def self.for_organization(organization) = new(TicketingProfile.for(organization).waitlist_rules, :box_office)

  # What a settings form sent, ready to keep.
  def self.attributes(raw)
    { "enabled" => raw[:enabled].to_s == "1", "way" => raw[:way].to_s.presence_in(WAYS.keys) || "order",
      "hold_minutes" => raw[:hold_minutes].to_i.then { |minutes| HOLDS.key?(minutes) ? minutes : DEFAULT_HOLD } }
  end

  def initialize(saved, source)
    saved = (saved || {}).to_h.stringify_keys
    @enabled = saved["enabled"] == true
    @way = saved["way"].to_s.presence_in(WAYS.keys) || "order"
    @hold_minutes = HOLDS.key?(saved["hold_minutes"].to_i) ? saved["hold_minutes"].to_i : DEFAULT_HOLD
    @source = source
  end

  def enabled? = enabled
  def in_order? = way == "order"
  def everyone? = way == "everyone"
  def by_hand? = way == "hand"
  def hold = hold_minutes.minutes
  def hold_words = HOLDS.fetch(hold_minutes)
  def way_label = WAYS.fetch(way).first

  # What someone joining is told happens when seats come back.
  def buyer_words
    if in_order? then "we will email you and hold them for #{hold_words}"
    elsif everyone? then "we will email everyone on the waitlist, and the first to purchase has them"
    else "the box office will email you"
    end
  end
end
