# frozen_string_literal: true

# How tickets can be priced, and how a production or a date is (Pay what
# you can, Tim 2026-12-19). The box office allows the ways (Ticketing
# settings → Fees and taxes, "How tickets can be priced"): Fixed price
# always, Pay what you can once it's switched on, off for every
# organization until then. A production chooses one way for its dates and a
# date can choose the other; a date never mixes them.
#
# Which way a date or production is priced is read from its ticket types:
# Pay what you can is one type marked pay_what_you_can (its price_cents the
# minimum), and the other way's types are put away (TicketTier#put_away).
#
# The amounts buyers choose from are the box office's, unless a production
# has its own, and a date with its own prices may have its own again: set
# the way donations are (DonationSettings).
class PricingOptions
  DEFAULT_AMOUNTS = [ 1000, 2000, 3000 ].freeze
  MAX_AMOUNTS = 4
  LEAST_PAID_CENTS = TicketTier::PWYC_LEAST_PAID_CENTS
  MOST_CENTS = TicketTier::PWYC_MOST_CENTS
  # The columns a production or a date overrides with.
  OWN = %i[pwyc_amounts pwyc_another_amount].freeze

  attr_reader :organization, :tier, :source

  # Courses (Tim, 2026-12-19): the same choices, from Courses settings. The
  # organization stands in for the box office, and a course or run's own
  # price_cents is its minimum.
  #
  # While Courses settings don't allow Pay what you can, nobody has set
  # amounts there, and a course priced that way got there through a
  # contract, which the box office's settings allowed: its amounts are the
  # box office's (Tim, 2026-12-21: "on my box office I have five, ten,
  # twenty and thirty ... and I said I didn't want to override it").
  CourseProfile = Struct.new(:organization) do
    def pwyc_enabled? = organization.course_pwyc_enabled?
    def pwyc_amounts = (box_office || organization_side).first
    def pwyc_another_amount = (box_office || organization_side).last
    def from_box_office? = box_office.present?

    private

    def organization_side = [ organization.course_pwyc_amounts, organization.course_pwyc_another_amount ]

    def box_office
      return @box_office if defined?(@box_office)

      box = (TicketingProfile.for(organization) unless organization.course_pwyc_enabled?)
      @box_office = ([ box.pwyc_amounts, box.pwyc_another_amount ] if box&.pwyc_enabled?)
    end
  end
  Floor = Struct.new(:price_cents)

  # Whose amounts a course overrides, and where they are set: "your
  # Courses settings'" or "your box office's", with that settings page.
  def self.course_amounts_from(organization)
    if CourseProfile.new(organization).from_box_office?
      [ "your box office's", Rails.application.routes.url_helpers.manage_ticketing_settings_section_path(section: "fees") ]
    else
      [ "your Courses settings'", Rails.application.routes.url_helpers.manage_course_settings_section_path(section: "fees") ]
    end
  end

  def self.for_courses(organization)
    new(profile: CourseProfile.new(organization), own: nil, source: :courses)
  end

  # A course (CourseSetup) or a run (CourseOffering): the run's own amounts
  # while it has its own prices, else the course's, else Courses settings'.
  def self.for_course(record)
    setup = record.is_a?(CourseSetup) ? record : CourseSetup.for(record.production)
    own, source = if record.is_a?(CourseOffering) && record.own_prices? && record.pwyc_amounts.present? then [ record, :run ]
    elsif setup.pwyc_amounts.present? then [ setup, :course ]
    else [ nil, :courses ]
    end
    floor = record.pricing == "pay_what_you_can" ? Floor.new(record.price_cents.to_i) : nil
    new(profile: CourseProfile.new(record.production.organization), own: own, source: source, tier: floor)
  end

  def self.for_organization(organization)
    new(profile: TicketingProfile.for(organization), own: nil, source: :box_office)
  end

  # A production's: its own amounts, else the box office's.
  def self.for_production(setup)
    own = setup.pwyc_amounts.present? ? setup : nil
    new(profile: TicketingProfile.for(setup.organization), own: own, source: own ? :production : :box_office,
        tier: setup.ticket_tiers.select { |t| t.persisted? && t.archived_at.nil? && !t.put_away && t.pay_what_you_can? }.first)
  end

  # A date's: its own (only while it has its own prices), else its
  # production's, else the box office's.
  def self.for(listing)
    setup = listing.production_ticketing
    own, source = if !listing.inherits_tiers && listing.pwyc_amounts.present? then [ listing, :date ]
    elsif setup&.pwyc_amounts.present? then [ setup, :production ]
    else [ nil, :box_office ]
    end
    new(profile: TicketingProfile.for(listing.organization), own: own, source: source,
        tier: listing.ticket_tiers.active.pay_what_you_can.first)
  end

  def initialize(profile:, own:, source:, tier: nil)
    @profile = profile
    @organization = profile.organization
    @source = source
    @tier = tier
    from = own || profile
    @amounts = self.class.clean_amounts(from.pwyc_amounts).presence || self.class.clean_amounts(profile.pwyc_amounts).presence || DEFAULT_AMOUNTS
    @another = from.pwyc_another_amount.nil? ? profile.pwyc_another_amount : from.pwyc_another_amount
  end

  # The box office lets productions and dates choose Pay what you can.
  def allowed? = @profile.pwyc_enabled?

  # This date (or production) is priced Pay what you can.
  def pay_what_you_can? = @tier.present?
  def pricing = pay_what_you_can? ? "pay_what_you_can" : "fixed"

  def minimum_cents = @tier&.price_cents.to_i
  def minimum? = minimum_cents.positive?

  # Every amount set, before the minimum takes any away (for settings).
  def all_amounts = @amounts

  # The amounts offered to a buyer: from the minimum up.
  def amounts = @amounts.select { |cents| cents >= minimum_cents }
  def another_amount? = @another ? true : false

  # Nothing offered at or above the minimum and no other amount: the buyer
  # can only choose the minimum, which is then the one amount offered.
  def offered = amounts.presence || (another_amount? ? [] : [ minimum_cents ])

  # Why an amount can't be paid for one ticket, or nil when it can.
  # any_amount: a sale already made somewhere else was for whatever it
  # was for, so only the minimum and the limits are held to.
  def amount_error(cents, any_amount: false)
    cents = cents.to_i
    return "Choose what you would like to pay for each ticket." if cents.negative?
    return "Enter an amount of at least #{money(minimum_cents)}." if cents < minimum_cents
    return "Enter $0.00 or an amount of at least #{money(LEAST_PAID_CENTS)}." if cents.between?(1, LEAST_PAID_CENTS - 1)
    return "Enter an amount of #{money(MOST_CENTS)} or less." if cents > MOST_CENTS
    return "Choose one of the amounts offered." unless any_amount || another_amount? || offered.include?(cents)

    nil
  end

  # The words a "from" price uses: "Pay what you can, from $5.00", or
  # "Pay what you can" with no minimum. Never "Free" or "From $0.00".
  def from_words = minimum? ? "#{TicketTier::PWYC_NAME}, from #{money(minimum_cents)}" : TicketTier::PWYC_NAME

  def minimum_words = minimum? ? "The minimum is #{money(minimum_cents)} for each ticket." : nil

  # Who uses Pay what you can now, by name: productions ("Community
  # Night") and dates of other productions ("Hamlet in the Park, March 15").
  def self.users(organization)
    tiers = TicketTier.active.pay_what_you_can
    productions = ProductionTicketing.where(organization_id: organization.id, id: tiers.select(:production_ticketing_id))
                                     .includes(:production).map { |setup| setup.production.name }
    dates = TicketListing.where(organization_id: organization.id, inherits_tiers: false, id: tiers.select(:ticket_listing_id))
                         .where.not(status: "canceled").includes(show: :production)
                         .select { |listing| listing.show.date_and_time&.future? }
                         .map { |listing| "#{listing.show.production.name}, #{listing.show.date_and_time.strftime('%B %-d')}" }
    (productions + dates).uniq
  end

  # The courses and runs priced Pay what you can now, by name.
  def self.course_users(organization)
    production_ids = Production.where(organization_id: organization.id).select(:id)
    courses = CourseSetup.where(production_id: production_ids, pricing: "pay_what_you_can").includes(:production).map { |s| s.production.name }
    runs = CourseOffering.where(production_id: production_ids, pricing: "pay_what_you_can", own_prices: true, status: CourseSetup::LIVE_STATUSES).map(&:title)
    (courses + runs).uniq
  end

  # Whole-dollar amounts from $1 to $10,000, each once, smallest first.
  def self.clean_amounts(raw)
    Array(raw).filter_map { |cents| cents.to_i if cents.to_i.between?(100, 1_000_000) }
              .map { |cents| (cents / 100) * 100 }.uniq.sort.first(MAX_AMOUNTS)
  end

  # Amounts typed as dollars ("10", "$25", "50.00") to cents.
  def self.amounts_from(raw)
    clean_amounts(Array(raw).map { |text| (text.to_s.delete("$, ").to_f * 100).round })
  end

  # Dollars typed into a field ("12", "$12.50") to cents; nil when empty.
  def self.cents_from(text)
    text = text.to_s.delete("$, ").strip
    return nil if text.empty? || !text.match?(/\A\d+(\.\d{1,2})?\z/)

    (BigDecimal(text) * 100).to_i
  end

  # What a production's or date's override fields save as: its own amounts
  # when the override is on, else nothing (it uses the level above).
  def self.own_attributes(raw)
    return OWN.index_with { nil } unless raw[:own_pwyc_amounts] == "1"

    { pwyc_amounts: amounts_from(raw[:pwyc_amounts]).presence || DEFAULT_AMOUNTS,
      pwyc_another_amount: raw[:pwyc_another_amount] == "1" }
  end

  private

  def money(cents) = ActiveSupport::NumberHelper.number_to_currency(cents / 100.0)
end
