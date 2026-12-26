# frozen_string_literal: true

# How an organization requests donations (Tim, 2026-12-08), set the way
# fees, comps, and refunds are: once for the box office (TicketingProfile),
# with a production able to use its own (ProductionTicketing), and a date
# its own again (TicketListing). Only the box office decides where
# donations are requested at all, whether there is a donation page, and
# whether the thank-you carries the tax sentence.
#
# "No donation today" is always offered and can't be switched off: a real
# $0 choice is what keeps a donation a gift and not the price of getting in.
class DonationSettings
  DEFAULT_AMOUNTS = [ 1000, 2000, 5000 ].freeze
  MAX_AMOUNTS = 4
  HEADING_LIMIT = 80
  MESSAGE_LIMIT = 300
  ROUNDINGS = [
    [ "dollar", "The next whole dollar", "Online, a $20.00 donation becomes $22.00, and you receive $20.56." ],
    [ "cent", "The fees to the cent", "Online, a $20.00 donation becomes $21.42, and you receive $20.00." ]
  ].freeze
  # The columns a production or a date overrides with.
  OWN = %i[donation_mode donation_heading donation_message donation_amounts donation_cover_fees donation_cover_rounding].freeze

  attr_reader :organization, :heading, :message, :amounts, :rounding, :source

  # The box office's own, whatever any production says.
  def self.for_organization(organization)
    profile = TicketingProfile.for(organization)
    new(organization: organization, profile: profile, own: nil, source: :box_office)
  end

  # A date's: its own, else its production's, else the box office's.
  def self.for(listing)
    profile = TicketingProfile.for(listing.organization)
    setup = listing.production_ticketing
    own, source = if listing.donation_mode.present? then [ listing, :date ]
    elsif setup&.donation_mode.present? then [ setup, :production ]
    else [ nil, :box_office ]
    end
    new(organization: listing.organization, profile: profile, own: own, source: source, listing: listing)
  end

  # A production's, for its settings page: its own, else the box office's.
  def self.for_production(setup)
    profile = TicketingProfile.for(setup.organization)
    own = setup.donation_mode.present? ? setup : nil
    new(organization: setup.organization, profile: profile, own: own, source: own ? :production : :box_office)
  end

  def initialize(organization:, profile:, own:, source:, listing: nil)
    @organization = organization
    @profile = profile
    @listing = listing
    @source = source
    @on = profile.donations_enabled? && (own.nil? || own.donation_mode == "request")
    from = own&.donation_mode == "request" ? own : profile
    @heading = from.donation_heading.presence || "Support #{organization.name}"
    @message = from.donation_message.to_s.strip.presence
    @amounts = self.class.clean_amounts(from.donation_amounts).presence || self.class.clean_amounts(profile.donation_amounts).presence || DEFAULT_AMOUNTS
    @cover_fees = from.donation_cover_fees.nil? ? profile.donation_cover_fees : from.donation_cover_fees
    @rounding = from.donation_cover_rounding.presence_in(TicketDonation::ROUNDINGS) || profile.donation_cover_rounding
  end

  # Donations are on for the box office at all.
  def enabled? = @profile.donations_enabled?
  # Requested here: on, and not switched off for this production or date.
  def requested? = @on && !contract_date?
  def cover_fees? = @cover_fees ? true : false
  # The thank-you carries the tax sentence: the organization is a kind of
  # nonprofit whose donations are tax-deductible (NonprofitStatus).
  def tax_receipts? = organization.nonprofit_status.deductible?
  def at_checkout? = requested? && @profile.donations_at_checkout?
  def at_door? = requested? && @profile.donations_at_door?
  def page? = enabled? && @profile.donation_page?

  # A date booked on another organization's contract never requests one:
  # whose gift it would be is not something a checkout box should decide.
  def contract_date? = @listing&.contract_id.present?

  # What a gift of this size is charged when the fees are covered, and what
  # the organization receives each way: the two buttons' numbers.
  def choices(amount_cents, alongside_cents: 0, in_person: false)
    plain = TicketDonation.quote(amount_cents: amount_cents, alongside_cents: alongside_cents, in_person: in_person)
    covered = TicketDonation.quote(amount_cents: amount_cents, covered: true, rounding: rounding,
                                   alongside_cents: alongside_cents, in_person: in_person)
    { plain: plain, covered: covered }
  end

  # Whole-dollar amounts from $1 to $10,000, each once, smallest first.
  def self.clean_amounts(raw)
    Array(raw).filter_map { |cents| cents.to_i if cents.to_i.between?(TicketDonation::MIN_CENTS, TicketDonation::MAX_CENTS) }
              .map { |cents| (cents / 100) * 100 }.uniq.sort.first(MAX_AMOUNTS)
  end

  # Amounts typed as dollars ("10", "$25", "50.00") to cents.
  def self.amounts_from(raw)
    clean_amounts(Array(raw).map { |text| (text.to_s.delete("$, ").to_f * 100).round })
  end

  # What a form's donation fields save as on a production or a date: its
  # own settings when the override is on, else nothing (it uses the one above).
  def self.own_attributes(raw)
    return OWN.index_with { nil } unless raw[:own_donations] == "1"
    return OWN.index_with { nil }.merge(donation_mode: "none") if raw[:donation_mode] == "none"

    { donation_mode: "request", donation_heading: raw[:donation_heading].to_s.squish.first(HEADING_LIMIT).presence,
      donation_message: raw[:donation_message].to_s.strip.first(MESSAGE_LIMIT).presence,
      donation_amounts: amounts_from(raw[:donation_amounts]).presence,
      donation_cover_fees: raw[:donation_cover_fees] == "1",
      donation_cover_rounding: raw[:donation_cover_rounding].presence_in(TicketDonation::ROUNDINGS) }
  end
end
