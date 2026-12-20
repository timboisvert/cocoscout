# frozen_string_literal: true

# Tickets to several shows sold as one thing: "Twilight Double Feature, both
# nights for $30", or Boylesque and Laugh Along Live on the same night. A
# dated pass names its shows and the ticket type at each; buying one takes a
# seat at every show (TicketCheckout.start_pass!), in one checkout with one
# payment, one order per show.
#
# Each show's ticket carries that show's share of the pass price, which is
# what its financials, any contract split and its tax see. The split is the
# manager's choice: in proportion to each show's regular price (the default),
# evenly, or shares they type that add up to the price.
class TicketPass < ApplicationRecord
  include HasWideImage

  # dated: fixed shows, seats taken at purchase. punch_card: N admissions to
  # use on what it covers, any mix. season: one seat a show, up to N shows.
  # subscription: a dated pass whose buyers keep the same seats at every
  # show (advanced ticketing §2a), renewed by invitation next season.
  KINDS = %w[dated punch_card season subscription].freeze
  CREDIT_KINDS = %w[punch_card season].freeze
  SPLITS = %w[regular_price even custom].freeze
  STATUSES = %w[draft on_sale closed].freeze
  # How a season's subscribers get their dates: a series (the same night and
  # the same seats at every show), "They choose" (a date and seats picked for
  # each production), or both.
  SUBSCRIBER_DATES = %w[series choose both].freeze

  belongs_to :organization
  has_many :pass_shows, -> { order(:position, :id) }, class_name: "TicketPassShow", dependent: :destroy, inverse_of: :ticket_pass
  has_many :tickets, dependent: :restrict_with_error
  has_many :coverages, class_name: "TicketPassCoverage", dependent: :destroy, inverse_of: :ticket_pass
  has_many :holdings, class_name: "TicketPassHolding", dependent: :restrict_with_error
  has_many :subscriptions, class_name: "TicketSubscription", dependent: :restrict_with_error
  has_many :series, -> { order(:position, :id) }, class_name: "TicketPassSeries", dependent: :destroy, inverse_of: :ticket_pass
  belongs_to :renews_from, class_name: "TicketPass", optional: true
  accepts_nested_attributes_for :pass_shows, allow_destroy: true, reject_if: ->(attrs) { attrs[:ticket_tier_id].blank? }
  accepts_nested_attributes_for :coverages, allow_destroy: true, reject_if: ->(attrs) { attrs[:production_id].blank? }

  normalizes :slug, with: ->(slug) { slug.to_s.parameterize.presence }

  validates :name, presence: true, length: { maximum: 80 }
  validates :slug, presence: true, uniqueness: { scope: :organization_id }
  validates :price_cents, numericality: { only_integer: true, greater_than_or_equal_to: 0 }
  validates :kind, inclusion: { in: KINDS }
  validates :split, inclusion: { in: SPLITS }
  validates :status, inclusion: { in: STATUSES }
  validates :max_sold, :max_per_order, numericality: { only_integer: true, greater_than: 0 }, allow_nil: true
  validates :subscriber_dates, inclusion: { in: SUBSCRIBER_DATES }
  validate :at_least_two_shows, if: -> { status == "on_sale" && !credit_kind? && !subscription? }
  validate :season_is_ready, if: -> { status == "on_sale" && subscription? }
  validate :custom_shares_add_up, if: -> { split == "custom" && !credit_kind? }
  validates :credits, numericality: { only_integer: true, greater_than: 0, less_than_or_equal_to: 100 }, if: :credit_kind?
  validates :ends_on, presence: true, if: :credit_kind?
  validate :covers_something, if: -> { credit_kind? && status == "on_sale" }

  before_validation { self.slug = name if slug.blank? && name.present? }
  after_save :adopt_loose_dates, if: :subscription?

  scope :on_sale, -> { where(status: "on_sale") }

  def credit_kind?
    kind.in?(CREDIT_KINDS)
  end

  def subscription? = kind == "subscription"

  # ---- A season: series, productions, and a price per zone ----

  def sells_series? = subscriber_dates != "choose"
  def sells_choice? = subscription? && subscriber_dates != "series"

  # The productions it covers, in the order they play (the rows of the grid).
  def season_productions
    first_date = pass_shows.includes(ticket_listing: :show).group_by { |row| row.ticket_listing.production_id }
                           .transform_values { |rows| rows.filter_map { |row| row.ticket_listing.starts_at }.min }
    coverages.includes(:production).sort_by { |coverage| [ first_date[coverage.production_id] || Time.zone.at(2**31), coverage.id ] }.map(&:production)
  end

  # The zones a subscriber can sit in: the names of the ticket types that
  # own seats on the season's dates ("Premium", "Standard", "Balcony").
  def zone_names
    listing_ids = pass_shows.map(&:ticket_listing_id)
    if listing_ids.empty? || sells_choice?
      listing_ids += organization.ticket_listings.where(production_id: coverages.select(:production_id)).pluck(:id)
    end
    tiers = TicketTier.where(ticket_listing_id: listing_ids.uniq, archived_at: nil, put_away: false).order(:position, :id).to_a
    tiers.reject { |tier| tier.bundle? || tier.lower_price? || tier.hidden? || tier.pay_what_you_can? }.map(&:name).uniq(&:downcase)
  end

  # A season is priced by zone once any zone has a price; before that it is
  # one price for the ticket type picked on each date.
  def zone_priced? = zone_prices.present?

  def zone_price_cents(name)
    key = zone_prices.keys.find { |zone| zone.casecmp?(name.to_s.strip) }
    key && zone_prices[key].to_i
  end

  # [ [ "Premium", 25000 ], ... ] in the order of the zones.
  def priced_zones
    zone_names.filter_map { |name| (cents = zone_price_cents(name)) && [ name, cents ] }
  end

  # The cells of the grid still to fill: [ series, production ] pairs.
  def empty_cells
    productions = coverages.map(&:production_id)
    series.flat_map do |one|
      filled = one.pass_shows.includes(:ticket_listing).map { |row| row.ticket_listing.production_id }
      (productions - filled).map { |production_id| [ one, production_id ] }
    end
  end

  # Why this season can't go on sale yet, in plain words; empty when it can.
  def season_problems
    problems = []
    kept = pass_shows.reject(&:marked_for_destruction?)
    groups = kept.group_by(&:ticket_pass_series_id).values
    if sells_series?
      problems << "Add a series and choose its dates." if groups.empty?
      problems << "A series needs at least two dates." if groups.any? { |rows| rows.size < 2 }
      problems << "Choose a date for every show in every series." if persisted? && empty_cells.any?
      charts = groups.map { |rows| rows.map { |row| row.ticket_listing&.effective_seat_chart } }
      problems << "Every date in a series must sell reserved seats on the same chart." if charts.any? { |list| list.any?(&:nil?) || list.uniq.size > 1 }
    end
    if sells_choice?
      problems << "Subscribers who choose their dates need at least two productions to choose from." if coverages.reject(&:marked_for_destruction?).size < 2
      problems << "Give at least one zone a price for the season." unless zone_priced?
    end
    problems << "Give at least one zone a price for the season." if persisted? && series.any? && !zone_priced? && price_cents.zero?
    problems.uniq
  end

  # What one credit counts at the show it's used on.
  def credit_value_cents
    credits.to_i.positive? ? price_cents / credits : 0
  end

  # A credit pass sells while it's on sale and hasn't ended.
  def selling_credits?(at = Time.current)
    status == "on_sale" && credit_kind? && ends_on.present? && at.to_date <= ends_on &&
      (sales_start_at.nil? || sales_start_at <= at) && (sales_end_at.nil? || at < sales_end_at) &&
      (max_sold.nil? || holdings.where(status: %w[active ended]).count < max_sold)
  end

  # The shows in date order, with what's needed to sell them.
  def rows
    pass_shows.includes(:ticket_tier, ticket_listing: [ :organization, { show: :location } ]).to_a
              .sort_by { |row| [ row.ticket_listing.starts_at || Time.zone.at(0), row.position ] }
  end

  # Each show's share of one pass, in the order of `rows`, adding up to the
  # price.
  def shares(for_rows = rows)
    case split
    when "even" then TicketPricing.share(price_cents, Array.new(for_rows.size, 1))
    when "custom" then for_rows.map { |row| row.share_cents.to_i }
    else TicketPricing.share(price_cents, for_rows.map { |row| row.ticket_tier.price_cents })
    end
  end

  # The regular prices added up: what the shows cost bought separately,
  # before fees and tax.
  def separately_cents(for_rows = rows)
    for_rows.sum { |row| row.ticket_tier.price_cents }
  end

  # What one pass really costs a buyer, fees and tax in: each show's share
  # with its tax, our 50¢ for each show, processing once.
  def all_in_price_cents(for_rows = rows)
    items = for_rows.zip(shares(for_rows)).map do |row, share|
      { price_cents: share, discount_cents: 0, tax_cents: TaxCalculator.for_ticket(row.ticket_listing, row.ticket_tier, share).added_cents }
    end
    TicketPricing.quote(items: items, fee_mode: fee_mode(for_rows)).total_cents
  end

  # The same shows bought one at a time, fees and tax in.
  def separately_all_in_cents(for_rows = rows)
    for_rows.sum { |row| TicketPricing.all_in_price_cents(row.ticket_listing, row.ticket_tier) }
  end

  # Who pays the fees: the first show's setting, or (a credit pass, no show
  # yet) the organization's default.
  def fee_mode(for_rows = rows)
    for_rows.first&.ticket_listing&.effective_fee_mode || organization.ticketing_profile&.default_fee_mode.presence || "buyer"
  end

  # Sales stop at the pass's own end, or when the first show's online sales
  # close, whichever is sooner.
  def closes_at(for_rows = rows)
    [ sales_end_at, *for_rows.map { |row| row.ticket_listing.off_sale_at } ].compact.min
  end

  # Renewal usually opens before the public sale: while a season is a draft
  # with its renewal open, last season's subscribers (and nobody else) can
  # purchase it.
  def renewals_open?(at = Time.current)
    subscription? && status.in?(%w[draft on_sale]) && renewal_closes_at.present? && renewal_closes_at > at
  end

  def selling?(at = Time.current, for_rows = rows, renewing: false)
    (status == "on_sale" || (renewing && renewals_open?(at))) && for_rows.size >= 2 &&
      (sales_start_at.nil? || sales_start_at <= at) &&
      (closes_at(for_rows).nil? || at < closes_at(for_rows)) &&
      for_rows.none? { |row| row.ticket_listing.status.in?(%w[canceled closed]) || row.ticket_listing.show.canceled } &&
      for_rows.all? { |row| row.ticket_tier.nil? || row.ticket_tier.available? }
  end

  # People who bought it (each has a ticket at every show; count the first).
  def sold_count(for_rows = rows)
    return 0 if for_rows.empty?

    tickets.where(ticket_listing_id: for_rows.first.ticket_listing_id, status: Ticket::SOLD_STATUSES).count
  end

  # How many more can sell: the fewest seats left at any show, and the cap.
  # Nil means no limit.
  def remaining(for_rows = rows)
    limits = for_rows.map { |row| row.ticket_listing.inventory.remaining(tier: row.ticket_tier) }
    limits << (max_sold - sold_count(for_rows)) if max_sold
    limits.compact.min&.clamp(0, nil)
  end

  def effective_max_per_order(for_rows = rows)
    max_per_order || for_rows.map { |row| row.ticket_listing.effective_max_per_order }.compact.min
  end

  # The picture: the pass's own wide image, else its first show's.
  def page_image_listing(for_rows = rows)
    for_rows.first&.ticket_listing
  end

  private

  def season_is_ready
    season_problems.each { |problem| errors.add(:base, problem) }
  end

  # Dates put on a subscription without a series (the pass form) become its
  # first series, and their productions the rows of its grid.
  def adopt_loose_dates
    loose = pass_shows.where(ticket_pass_series_id: nil)
    return unless loose.exists?

    home = series.first || series.create!(name: "Series", position: 0)
    loose.update_all(ticket_pass_series_id: home.id)
    production_ids = TicketListing.where(id: pass_shows.select(:ticket_listing_id)).distinct.pluck(:production_id).compact
    (production_ids - coverages.pluck(:production_id)).each { |production_id| coverages.create!(production_id: production_id) }
    pass_shows.reset
    series.reset
    coverages.reset
  end

  def covers_something
    errors.add(:base, "A pass used later needs at least one production it covers") if coverages.reject(&:marked_for_destruction?).empty?
  end

  def at_least_two_shows
    errors.add(:base, "A pass needs at least two shows") if pass_shows.reject(&:marked_for_destruction?).size < 2
  end

  def custom_shares_add_up
    kept = pass_shows.reject(&:marked_for_destruction?)
    total = kept.sum { |row| row.share_cents.to_i }
    return if total == price_cents

    errors.add(:base, "The shows' shares add up to #{ActiveSupport::NumberHelper.number_to_currency(total / 100.0)}, " \
                      "not the pass price of #{ActiveSupport::NumberHelper.number_to_currency(price_cents / 100.0)}")
  end
end
