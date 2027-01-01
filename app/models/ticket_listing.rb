# frozen_string_literal: true

# One show, for sale. Everything a buyer sees about a night comes from here
# and its show: the tiers and their seats, when sales open and close, and the
# fee switch (who pays our 50¢ and card processing).
#
# Nothing goes on sale by itself: a listing starts as a draft, and a manager
# puts it on sale (or schedules on_sale_at) — unless its production has
# ticketing set up (ProductionTicketing), which lists the shows it includes
# with their sales windows. Then a blank field here means "the production's":
# read them through the effective_* methods.
class TicketListing < ApplicationRecord
  STATUSES = %w[draft on_sale paused closed canceled].freeze
  # A date the public sees listed: on sale or about to be, paused, or closed
  # online. Never a draft or a canceled one.
  PUBLIC_STATUSES = %w[on_sale paused closed].freeze
  # Online sales close at showtime unless the theater says otherwise; after
  # that it's door sales.
  DEFAULT_RUNTIME = 2.hours
  # "Only N left" shows from this many seats left, unless the production or
  # the date says otherwise.
  LOW_STOCK_DEFAULT = 5

  belongs_to :organization
  belongs_to :show
  belongs_to :production
  belongs_to :contract, optional: true
  # This date's own way of selling seats; nil uses the production's, then
  # the room's (advanced ticketing §1).
  belongs_to :seat_chart, optional: true
  validates :seating_mode, inclusion: { in: RoomTicketingSetting::SEATING_MODES }, allow_nil: true
  has_many :seat_holds, class_name: "TicketSeatHold", dependent: :destroy

  # A date's own tagline and description are the show's (Show#tagline,
  # Show#description; moved there 2026-12-01). The old column stays one
  # release, unread, and is dropped after.
  self.ignored_columns += %w[tagline]
  # show.changed: the title an organization's own website shows for this
  # date's ticket page is different now (Show sends it for the date itself,
  # its tagline, description and poster).
  after_commit :publish_words_change, on: :update

  has_many :ticket_tiers, -> { order(:position, :id) }, dependent: :destroy, inverse_of: :ticket_listing
  has_many :ticket_orders, dependent: :restrict_with_error
  has_many :ticket_donations, dependent: :nullify
  has_many :tickets
  has_many :ticket_discount_codes, dependent: :destroy
  has_many :ticket_order_items
  has_many :ticket_outside_sales, dependent: :destroy
  has_many :waitlist_entries, class_name: "TicketWaitlistEntry", dependent: :destroy
  # What phones did while working the door with no connection (TicketDoorActions).
  has_many :door_actions, class_name: "TicketDoorAction", dependent: :delete_all
  has_many :group_bookings, class_name: "TicketGroupBooking", dependent: :restrict_with_error
  has_many :quantity_holds, class_name: "TicketQuantityHold", dependent: :destroy
  has_many :comp_requests, dependent: :destroy

  # Prices are edited in place on the listing page; an empty new row is skipped.
  accepts_nested_attributes_for :ticket_tiers, allow_destroy: true,
                                reject_if: ->(attrs) { attrs["id"].blank? && attrs["name"].blank? && attrs["price_cents"].to_i.zero? }

  validates :status, inclusion: { in: STATUSES }
  validates :slug, presence: true, uniqueness: { scope: :organization_id },
                   format: { with: /\A[a-z0-9][a-z0-9-]*\z/ }
  validates :fee_mode, inclusion: { in: TicketingProfile::FEE_MODES }, allow_nil: true
  validates :cash_tax, inclusion: { in: TicketingProfile::CASH_TAXES }, allow_nil: true
  validates :price_display, inclusion: { in: TicketingProfile::PRICE_DISPLAYS }, allow_nil: true
  # Its own refund policy, or (blank) its production's, then the box
  # office's (RefundPolicy.for).
  normalizes :refund_policy, with: ->(value) { value.to_s.strip.presence }
  validates :refund_policy, inclusion: { in: RefundPolicy::KINDS }, allow_nil: true
  validates :refund_window_hours, numericality: { only_integer: true, in: 0..RefundPolicy::MAX_HOURS }, allow_nil: true
  validates :refund_policy_note, length: { maximum: RefundPolicy::NOTE_LIMIT }
  validates :max_per_order, numericality: { only_integer: true, in: 1..100 }, allow_nil: true
  # Blank follows the production; 0 is all ages for this date (AgeLimit).
  validates :minimum_age, numericality: { only_integer: true, in: 0..AgeLimit::AGES.max }, allow_nil: true
  validate :show_belongs_to_organization

  before_validation :take_production_and_organization_from_show, on: :create
  before_validation :default_slug, on: :create
  before_validation :default_off_sale_at, on: :create
  before_save :note_first_public
  before_create :take_access_places_from_production
  # A date with nothing sold can go with its show, taking its abandoned
  # checkouts and given-back comps along; once anyone has really bought, the
  # show has to be cancelled (and refunded) instead.
  before_destroy :keep_listings_with_orders, prepend: true

  # The orders that make this date worth keeping (TicketOrder#disposable?
  # says which don't): the one test for "did anything sell here?" wherever a
  # date can be removed.
  def orders_worth_keeping
    ticket_orders.includes(:tickets, :ticket_order_items, :ticket_purchase).reject(&:disposable?)
  end

  def worth_keeping?
    orders_worth_keeping.any?
  end

  # Dates the public has been shown: never a draft, and never a draft that
  # was canceled with its show (#announced?).
  scope :announced, -> { where.not(status: "draft").where.not(first_public_at: nil) }

  scope :on_sale_now, ->(at = Time.current) {
    where(status: "on_sale")
      .where("ticket_listings.on_sale_at IS NULL OR ticket_listings.on_sale_at <= ?", at)
      .where("ticket_listings.off_sale_at IS NULL OR ticket_listings.off_sale_at > ?", at)
  }

  # What buyers see a show called: the listing's own title, else the
  # production ticketing's, else the show's own name, else the production's.
  # (Never the calendar's suggested name — "The Late Show Show" — which is for
  # managers' lists.)
  def display_title
    title.presence || production_ticketing&.title.presence || show.secondary_name.presence || production&.name || show.display_name
  end

  # Has the public ever been shown this date? A draft hasn't, and neither
  # has a draft that was canceled with its show: its status says "canceled"
  # like a date people purchased tickets for, but it was never announced,
  # so its page stays the organization's own.
  def announced?
    status != "draft" && first_public_at.present?
  end

  def note_first_public
    return unless PUBLIC_STATUSES.include?(status)

    self.first_public_at ||= Time.current
    self.first_starts_at ||= show&.date_and_time
  end

  # The time this date was first announced for, when it has moved since
  # (the 1.7 plan's §1, step 3): search engines are told Rescheduled and
  # the previous start. nil for a date still at its first time.
  def rescheduled_from
    return nil unless announced? && first_starts_at && show&.date_and_time
    return nil if first_starts_at.to_i == show.date_and_time.to_i

    first_starts_at
  end

  # Who's billed on this date: its own names, else the production's ticket
  # page's. Search engines list them as the performers.
  def effective_performers
    performers.presence || production_ticketing&.performers.presence || []
  end

  # "Ada Lopez, The Late Crew" as typed, to a list of names.
  def self.performer_names(words)
    words.to_s.split(/[,\n]/).map(&:squish).compact_blank.uniq.first(20)
  end

  def publish_words_change
    changed = saved_changes.keys & %w[title]
    return if changed.empty? || show.nil?

    Webhooks.safely("show.changed") do
      TimeZones.use(organization&.time_zone || TimeZones.default) do
        Webhooks.publish(organization, "show.changed") { { show: Api::Presenters.show(show), changed: changed } }
      end
    end
  end

  # A title this date has of its own, or nil: one set on its ticketing Page
  # tab, or a name given to the show that isn't just the suggested one (when
  # the production's ticketing doesn't title every date). Its ticket page
  # leads with it, and its manager page says it.
  def own_title
    mine = title.presence || (show&.name_subtitle.presence if production_ticketing&.title.blank?)
    mine unless mine == (production_ticketing&.title.presence || production&.name)
  end

  # The production's ticketing setup, when it has one.
  def production_ticketing
    return @production_ticketing if defined?(@production_ticketing)

    @production_ticketing = production&.production_ticketing
  end

  # The date's own words, the production's ticketing setup, then the
  # production's: the contractor's own production's first, when the show is
  # theirs and sold here under a connected contract (Show#effective_description).
  def effective_description
    show&.effective_description
  end

  def effective_door_note
    door_note.presence || production_ticketing&.door_note.presence
  end

  def effective_age_note
    age_note.presence || production_ticketing&.age_note.presence
  end

  def effective_accessibility_note
    accessibility_note.presence || production_ticketing&.accessibility_note.presence
  end

  # The youngest anyone at this date can be, or nil for all ages: its own,
  # else its production's.
  def effective_minimum_age
    age = minimum_age.nil? ? production_ticketing&.minimum_age : minimum_age
    age if age.to_i.positive?
  end

  # "Ages 21 and over", with any note about ages after it; nil for all ages
  # and no note. label: true leaves off "Ages" for a spot already labeled.
  def age_words(label: false)
    age = effective_minimum_age
    [ label ? AgeLimit.label(age) : AgeLimit.words(age), effective_age_note ].compact_blank.join(" · ").presence
  end

  # Products a buyer can add at this date's checkout: the production's,
  # unless this date switched them off (sell_products). A date without a
  # production setup offers none. At the door (at_door) only when the
  # production sells its products there too: a pre-sold bottle isn't a door
  # item unless the theater says so.
  def product_offers(at_door: false)
    return [] unless sell_products && production_ticketing
    return [] if at_door && !production_ticketing.products_at_door

    production_ticketing.product_offers
  end

  # Before this date's door opens (DoorTonight :before), the door can sell
  # ahead but checks nobody in, and sells what's on sale online at its online
  # price (Tim, 2026-10-23).
  def door_ahead?(at = Time.current)
    DoorTonight.phase(self, at: at) == :before
  end

  # The ticket types the door sells: on the night, every type on the show
  # that sells at the door; ahead, only the ones selling online right now (no
  # door-only types, sales windows kept, no code-only ones).
  def door_tiers(at = Time.current)
    tiers = ticket_tiers.active
    return tiers.select(&:door_sellable?) unless door_ahead?(at)
    return [] unless selling?(at)

    tiers.select { |tier| tier.selling?(at) && !tier.hidden? }
  end

  # The products the door sells along with tickets: online's ahead.
  def door_product_offers(at = Time.current)
    product_offers(at_door: !door_ahead?(at))
  end

  def starts_at
    show.date_and_time
  end

  def ends_at
    starts_at && starts_at + (show.duration_minutes.to_i.positive? ? show.duration_minutes.minutes : DEFAULT_RUNTIME)
  end

  # This date takes its own prices (the Tickets tab's override, or a
  # production switching ways while this date has sold): its copies of the
  # production's types become its own, each keeping its seats on the chart
  # (a lower price stays good in the same types).
  def take_own_prices!
    copies = ticket_tiers.includes(:source_tier).to_a
    by_source = copies.index_by(&:source_tier_id)
    copies.each do |copy|
      source = copy.source_tier
      next if source.nil? || copy.zones.exists?

      if source.good_in_tier_ids.any?
        copy.update_columns(good_in_tier_ids: source.good_in_tier_ids.filter_map { |id| by_source[id]&.id })
      else
        source.zone_parts.each { |part| copy.zones.create!(seat_section_id: part.seat_section_id, row_labels: part.row_labels) }
      end
    end
    update!(inherits_tiers: false)
    ticket_tiers.update_all(source_tier_id: nil, updated_at: Time.current)
  end

  def effective_fee_mode
    fee_mode.presence || production_ticketing&.fee_mode.presence || profile&.default_fee_mode || "buyer"
  end

  # Cash at the door: this date's say, else its production's, else the box
  # office's. "included" holds the tax included in the price paid in cash.
  def effective_cash_tax
    cash_tax.presence || production_ticketing&.cash_tax.presence || profile&.cash_tax || "same"
  end

  # The tax mode a cash sale forces on the tax engine: "included", or nil
  # to leave it to the organization's tax setting.
  def cash_tax_mode
    effective_cash_tax == "included" ? "included" : nil
  end

  def effective_max_per_order
    max_per_order || production_ticketing&.max_per_order || profile&.default_max_per_order || 10
  end

  def effective_low_stock_threshold
    low_stock_threshold || production_ticketing&.low_stock_threshold || LOW_STOCK_DEFAULT
  end

  # --- Comps -----------------------------------------------------------------
  #
  # The comp rules this date follows (CompRules): its own (own_comps on),
  # else its production's own, else the box office's (TicketingProfile).
  # Each side's rule comes whole from that one place. The house limit is
  # always the box office's.
  include CompRules
  include HasPageColors

  def comp_rules_source
    return :listing if own_comps
    return :production if production_ticketing&.own_comps

    :profile
  end

  def comp_rules
    case comp_rules_source
    when :listing then self
    when :production then production_ticketing
    else house_comp_rules
    end
  end

  def house_comp_rules
    profile || TicketingProfile.new
  end

  def effective_comps_enabled
    comp_rules.comps_enabled != false
  end

  # One side's rule for this date (CompRules::Side): :team or :contract.
  def comp_side_rules(side)
    comp_rules.comp_side(side)
  end

  # Whether a side may request more comps for this date (CompRequest): only
  # a side that issues comps and has a number to run out of, its own or the
  # house limit's.
  def comp_requests_allowed?(side)
    rule = comp_side_rules(side)
    effective_comps_enabled && rule.issues && rule.requests && (rule.limited? || house_comps_limited?)
  end

  # The comps approved on top of the rules for this date (Tim, 2026-11-20:
  # an approved request sets the number for that date, whatever the caps
  # said). One side's, or every side's.
  def approved_comp_extra(side = nil)
    scope = comp_requests.approved
    scope = scope.where(side: side.to_s) if side
    scope.sum(:approved_quantity)
  end

  def house_comps_limited?
    house_comp_rules.comps_limit == "fixed"
  end

  # How many comps can still be issued under the house limit, whoever
  # issues them: nil when there's no house limit. Per show counts this
  # date; per day counts every show the organization has that day.
  def comps_left
    return nil unless house_comps_limited?

    house = house_comp_rules
    if house.house_comps_period == "day"
      ids = same_day_listing_ids
      extra = CompRequest.approved.where(ticket_listing_id: ids).sum(:approved_quantity)
      [ house.comps_per_show + extra - TicketListing.comps_held(ids), 0 ].max
    else
      [ house.comps_per_show + approved_comp_extra - Ticketing::ListingStats.of(self).comps, 0 ].max
    end
  end

  # The dates on the same day as this one (the organization's time zone):
  # every one the organization has, or production: true, just this
  # production's.
  def same_day_listing_ids(production: false)
    zone = organization.time_zone.presence || Time.zone.name
    day = show.date_and_time.in_time_zone(zone)
    scope = TicketListing.where(organization_id: organization_id).joins(:show)
                         .where(shows: { date_and_time: day.beginning_of_day..day.end_of_day })
    scope = scope.where(production_id: production_id) if production
    scope.pluck(:id)
  end

  # Comp tickets held on these dates, whoever issued them.
  def self.comps_held(ids)
    Ticket.joins(:ticket_order).where(ticket_listing_id: ids, status: Ticket::SOLD_STATUSES)
          .where(ticket_orders: { channel: "comp", status: TicketOrder::WAS_PAID }).count
  end

  # "Only 3 left" when a count is at or under the threshold, else nil.
  def low_stock_note(left)
    "Only #{left} left" if left && left.positive? && left <= effective_low_stock_threshold
  end

  def buyer_pays_fees?
    effective_fee_mode == "buyer"
  end

  # Whether this date's prices read before taxes and fees ("$20.00 + taxes
  # & fees"): the box office's choice (Ticketing settings → Box office).
  # How prices are shown: this date's say, else its production's, else the
  # box office's.
  def effective_price_display
    price_display.presence || production_ticketing&.price_display.presence || profile&.price_display || "all_in"
  end

  def prices_before_extras?
    effective_price_display == "base"
  end

  # When members may buy (advanced ticketing §2b): the date's own time, else
  # public on-sale less the longest early access any level on sale gives.
  def effective_members_on_sale_at
    return members_on_sale_at if members_on_sale_at
    return nil unless on_sale_at

    days = organization.ticket_membership_levels.on_sale.maximum(:presale_days).to_i
    days.positive? ? on_sale_at - days.days : nil
  end

  # Before public on-sale but inside the members' window.
  def members_presale_open?(at = Time.current)
    from = effective_members_on_sale_at
    status == "on_sale" && !show.canceled && on_sale_at && on_sale_at > at && from && from <= at && (off_sale_at.nil? || at < off_sale_at)
  end

  # Selling online right now: put on sale, inside its window, show not cancelled.
  def selling?(at = Time.current)
    status == "on_sale" && !show.canceled &&
      (on_sale_at.nil? || on_sale_at <= at) &&
      (off_sale_at.nil? || at < off_sale_at)
  end

  # A page of many dates reads these for all of them at once and hands each
  # listing its own (Ticketing::PageReads). Nothing that sells a seat does.
  attr_writer :inventory, :price_rules
  attr_accessor :tax_book

  def inventory
    @inventory || Ticketing::Inventory.new(self)
  end

  # The production's pricing rules, in order, read once per request.
  def price_rules
    @price_rules ||= production_ticketing ? production_ticketing.price_rules.enabled.in_order.includes(:ticket_tier).to_a : []
  end

  # --- Seating ---------------------------------------------------------------
  #
  # The chain: this date, then its production, then the room it's in
  # (RoomTicketingSetting). General admission unless something says seats.

  # A batch reader that already has the room's setting hands it over
  # (Ticketing::ListingStats.preload_seating); nil means the room has none.
  attr_writer :room_ticketing_setting

  def room_ticketing_setting
    return @room_ticketing_setting if defined?(@room_ticketing_setting)

    room = show.location_space
    @room_ticketing_setting = room && RoomTicketingSetting.find_by(location_space_id: room.id)
  end

  # Sold tickets with seat numbers on this date: its chart can't change
  # under them (advanced ticketing §1, "changing one date after sales").
  def seats_in_use?
    tickets.where(status: Ticket::SOLD_STATUSES).where.not(seat_id: nil).exists?
  end

  def effective_seating_mode
    seating_mode.presence || production_ticketing&.seating_mode.presence || room_ticketing_setting&.seating_mode || "general"
  end

  # A date sold by count has no chart: its room keeps a default chart
  # whichever way the room sells.
  def effective_seat_chart
    return nil if effective_seating_mode == "general"
    return @effective_seat_chart if defined?(@effective_seat_chart)

    @effective_seat_chart = seat_chart || productions_chart_here || room_ticketing_setting&.default_seat_chart
  end

  # A production's chart is one of a room's charts, so it is for the
  # production's dates in that room. A date in another room sells on its own
  # room's default chart.
  def productions_chart_here
    chart = production_ticketing&.seat_chart
    chart if chart && chart.location_space_id == show.location_space_id
  end

  # Sold by the seat (reserved or mixed, with a chart to sell from).
  def seated? = effective_seat_chart.present?

  def seating_mode_label
    seated? ? RoomTicketingSetting::SEATING_MODE_LABELS.fetch(effective_seat_chart.kind) : "General admission"
  end

  # People can join this date's waitlist right now (Ticketing::Waitlist).
  def waitlist_open?(inventory = self.inventory)
    Ticketing::Waitlist.open?(self, inventory)
  end

  # Wheelchair spaces and companion seats wait for someone who needs them
  # while other seats of their price are free, unless the box office let
  # them go to everyone on this date (the date's seat map).
  def access_seats_kept? = access_seats_let_go_at.nil?

  # "2 wheelchair spaces and 2 companion places", for the places a date
  # sold by count holds for access; nil when it holds none.
  def access_places_words(places = inventory.access_places)
    return nil if places.empty?

    places.map { |kind, n| "#{n} #{(kind == 'wheelchair' ? 'wheelchair space' : 'companion place').pluralize(n)}" }.to_sentence
  end

  private

  def profile
    organization&.ticketing_profile
  end

  # The places a production holds for access on each date sold by count.
  def take_access_places_from_production
    setup = production_ticketing or return
    self.access_wheelchair_places ||= setup.access_wheelchair_places
    self.access_companion_places ||= setup.access_companion_places
  end

  def take_production_and_organization_from_show
    return unless show

    self.production ||= show.production
    self.organization ||= show.production&.organization
  end

  # "animorphs-oct-10", "animorphs-oct-10-9pm" when the night has two shows.
  def default_slug
    return if slug.present? || show.nil?

    name = (production&.name || show.display_name).to_s.parameterize.first(40).delete_suffix("-").presence || "show"
    date = show.date_and_time
    base = date ? "#{name}-#{date.strftime('%b').downcase}-#{date.day}" : name
    candidate = base
    if organization && TicketListing.where(organization: organization, slug: candidate).exists?
      candidate = "#{base}-#{date.strftime('%-l%P').delete(' ')}" if date
      n = 1
      while TicketListing.where(organization: organization, slug: candidate).exists?
        n += 1
        candidate = "#{base}-#{n}"
      end
    end
    self.slug = candidate
  end

  def default_off_sale_at
    self.off_sale_at ||= production_ticketing ? production_ticketing.off_sale_at_for(show&.date_and_time) : show&.date_and_time
  end

  def show_belongs_to_organization
    return unless show && organization

    errors.add(:show, "belongs to another organization") unless show.production&.organization_id == organization_id
    errors.add(:production, "doesn't match the show") if production_id && show.production_id != production_id
  end

  def keep_listings_with_orders
    if worth_keeping?
      errors.add(:base, "People hold tickets for this show. Cancel it and refund buyers instead.")
      throw :abort
    end
    if TicketPassShow.where(ticket_listing_id: id).exists?
      errors.add(:base, "A season or a multi-show pass includes this show. Take it out of those first.")
      throw :abort
    end

    orders = ticket_orders.reload.to_a
    if (live = orders.find { |order| order.money_path != "none" && !order.release_payment_intents! })
      errors.add(:base, live.errors.full_messages.to_sentence)
      throw :abort
    end
    orders.each(&:destroy!)
    ticket_orders.reset # so restrict_with_error sees them gone
  rescue Stripe::StripeError => e
    errors.add(:base, "Couldn't reach Stripe to close an abandoned checkout (#{e.message}). Try again.")
    throw :abort
  end
end
