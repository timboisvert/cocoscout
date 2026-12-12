# frozen_string_literal: true

# Ticketing set up once for a whole production — the way most shows run, as
# repeating dates — modeled on how sign-ups handle repeating events:
#
#   which events  — the kinds of event the box office sells (Shows, to
#                   start: TicketingProfile#ticketed_event_types), kinds of
#                   its own, or dates picked by hand (event_matching: nil /
#                   event_types / manual); a date can still answer for itself
#                   (Show#tickets_mode)
#   when sales open — as soon as a date is listed, or N days before it
#                   (schedule_mode: immediate / relative), and online sales
#                   close at showtime or a set time before
#   the rest      — ticket types (each with its own seats) and prices, fees,
#                   the most per order, the page's words and notes
#
# Every included show gets a listing from this setup (ProductionTicketingDates),
# and shows added to the calendar later join on their own. A show can still
# change its own: a listing's blank field reads the production's
# (TicketListing#effective_*), and its ticket types are copies of these, kept in
# sync while the listing inherits_tiers (ProductionTicketingSync). The time
# always comes from the calendar.
class ProductionTicketing < ApplicationRecord
  # Dates kept out of sales now say so themselves (Show#tickets_mode "none");
  # the column goes in a later migration.
  self.ignored_columns += [ "excluded_show_ids" ]
  # nil: the box office's event types. "event_types": its own (event_type_filter).
  # "manual": only the dates picked (production_ticketing_shows).
  EVENT_MATCHING = %w[event_types manual].freeze
  SCHEDULE_MODES = %w[immediate relative].freeze

  belongs_to :organization
  belongs_to :production
  # How this production's dates sell seats (advanced ticketing §1): nil
  # follows each room's own setting; else general, reserved or mixed, on
  # this chart.
  belongs_to :seat_chart, optional: true
  # The ticket set its ticket types started from (TicketSet): a memory, not a link.
  belongs_to :ticket_set, optional: true
  # Seats held on every date (ProductionSeatHold, Ticketing::StandingHolds).
  has_many :standing_holds, -> { order(:created_at, :id) }, class_name: "ProductionSeatHold", dependent: :destroy
  validates :seating_mode, inclusion: { in: RoomTicketingSetting::SEATING_MODES }, allow_nil: true

  # The ticket page's own words, when they differ from the production's.
  has_rich_text :description

  has_many :ticket_tiers, -> { order(:position, :id) }, dependent: :destroy, inverse_of: :production_ticketing
  has_many :price_rules, class_name: "TicketPriceRule", dependent: :destroy, inverse_of: :production_ticketing
  has_many :production_ticketing_shows, dependent: :delete_all
  has_many :production_ticketing_products, -> { order(:position, :id) }, dependent: :destroy, inverse_of: :production_ticketing
  has_many :ticket_products, through: :production_ticketing_products
  has_many :selected_shows, through: :production_ticketing_shows, source: :show

  accepts_nested_attributes_for :ticket_tiers, allow_destroy: true,
                                reject_if: ->(attrs) { attrs["id"].blank? && attrs["name"].blank? && attrs["price_cents"].to_i.zero? }

  validates :production_id, uniqueness: true
  validates :event_matching, inclusion: { in: EVENT_MATCHING }, allow_nil: true
  validates :schedule_mode, inclusion: { in: SCHEDULE_MODES }
  validates :opens_days_before, numericality: { only_integer: true, in: 1..365 }
  validates :online_close_minutes, numericality: { only_integer: true, in: 0..1440 }
  # Its own refund policy, or (blank) the box office's (RefundPolicy.for).
  normalizes :refund_policy, with: ->(value) { value.to_s.strip.presence }
  validates :refund_policy, inclusion: { in: RefundPolicy::KINDS }, allow_nil: true
  validates :refund_window_hours, numericality: { only_integer: true, in: 0..RefundPolicy::MAX_HOURS }, allow_nil: true
  validates :refund_policy_note, length: { maximum: RefundPolicy::NOTE_LIMIT }
  validates :fee_mode, inclusion: { in: TicketingProfile::FEE_MODES }, allow_nil: true
  validates :cash_tax, inclusion: { in: TicketingProfile::CASH_TAXES }, allow_nil: true
  validates :price_display, inclusion: { in: TicketingProfile::PRICE_DISPLAYS }, allow_nil: true
  validates :max_per_order, numericality: { only_integer: true, in: 1..100 }, allow_nil: true
  # Its own comp rules (own_comps on), or the box office's (CompRules).
  include CompRules
  include HasPageColors
  validates :team_comps_limit, :contract_comps_limit, inclusion: { in: CompRules::SIDE_LIMITS }, allow_nil: true
  validates :team_comps_per_show, :contract_comps_per_show, numericality: { only_integer: true, in: 0..10_000 }, allow_nil: true
  # Blank is all ages (AgeLimit).
  validates :minimum_age, numericality: { only_integer: true, in: AgeLimit::AGES }, allow_nil: true
  validate :production_belongs_to_organization

  # The ticket page's own address, /tickets/<org>/<page_key>, when it isn't
  # the production's public URL (blank: Production#ticket_page_key). A show
  # renamed after its links went out changes it here; the addresses it had
  # (old_page_keys) keep landing on the page.
  PAGE_KEY = /\A[a-z0-9][a-z0-9-]{2,29}\z/
  # "members" and "access" are 1.4's own pages under the box office's address.
  RESERVED_PAGE_KEYS = %w[passes checkout embed orders members access give].freeze
  normalizes :page_key, with: ->(value) { value.to_s.strip.downcase.presence }
  before_validation { self.page_key = nil if page_key.present? && page_key == production&.public_key }
  validates :page_key, format: { with: PAGE_KEY, message: "must be 3 to 30 lowercase letters, numbers, and hyphens" }, allow_nil: true
  validate :page_key_is_free, if: -> { page_key.present? && page_key_changed? }
  before_save :keep_old_page_key, if: :page_key_changed?

  before_validation { self.organization ||= production&.organization }

  # The production whose ticket page is, or used to be, at this address.
  def self.production_at(organization, key)
    where(organization_id: organization.id).find_by(page_key: key)&.production
  end

  def self.production_once_at(organization, key)
    where(organization_id: organization.id).where("old_page_keys @> ?", [ key ].to_json).order(updated_at: :desc).first&.production
  end
  before_validation { self.event_type_filter = Array(event_type_filter).compact_blank.map(&:to_s).uniq }
  # The production's short code is issued the first time it's set up to sell.
  after_create_commit { ShortLink.canonical_for!(production) }
  # Places held for access on each date sold by count (accessibility plan
  # §4): the dates carry the same two numbers, so the seat counter reads
  # them without coming back here.
  validates :access_wheelchair_places, :access_companion_places, numericality: { only_integer: true, greater_than: 0, less_than_or_equal_to: 200 }, allow_nil: true
  after_save :copy_access_places_to_dates, if: -> { saved_change_to_access_wheelchair_places? || saved_change_to_access_companion_places? }

  def access_places? = access_wheelchair_places.to_i.positive?

  def copy_access_places_to_dates
    TicketListing.where(production_id: production_id, organization_id: organization_id)
                 .update_all(access_wheelchair_places: access_wheelchair_places, access_companion_places: access_companion_places, updated_at: Time.current)
  end

  # The production's setup, made (switched off) the first time anyone asks.
  def self.for(production)
    production.production_ticketing || production.create_production_ticketing!(organization: production.organization)
  rescue ActiveRecord::RecordNotUnique
    production.reload.production_ticketing
  end

  # The products upsold at this production's checkout, in order, priced as
  # this production sells them (TicketProductOffer). Archived products drop out.
  def product_offers
    production_ticketing_products.includes(:ticket_product).select { |row| row.ticket_product.archived_at.nil? }.map(&:offer)
  end

  # "Ages 21 and over", with any note about ages after it; nil for all ages.
  def age_words
    [ AgeLimit.words(minimum_age), age_note ].compact_blank.join(" · ").presence
  end

  # Every show of the production that has a listing.
  def listings
    TicketListing.where(production_id: production_id)
  end

  # The production's upcoming, uncanceled shows this setup sells: those of
  # its event types (or the dates picked by hand), and any date sold here
  # though it isn't one of them. A date sold somewhere else or with no
  # tickets of its own is never one.
  def matching_shows(now: Time.current)
    base = production.shows.where(canceled: false).where("shows.date_and_time > ?", now)
                     .where(tickets_mode: [ nil, "cocoscout" ])
    chosen = event_matching == "manual" ? base.where(id: production_ticketing_shows.select(:show_id)) : base.where(event_type: event_types)
    base.where(tickets_mode: "cocoscout").or(chosen.where(tickets_mode: nil))
  end

  # The kinds of event this production sells on its own: its own choice, or
  # the box office's. None for one that sells only the dates picked by hand.
  def event_types
    case event_matching
    when "manual" then []
    when "event_types" then event_type_filter
    else box_office_event_types
    end
  end

  def box_office_event_types
    organization&.ticketing_profile&.ticketed_event_types || TicketingProfile.column_defaults["ticketed_event_types"]
  end

  # Would a new date of this kind go on sale by the production's own rule,
  # before the date answers for itself?
  def sells_kind?(event_type) = event_types.include?(event_type.to_s)

  # When online sales open for a show: right away, or N days before it.
  def on_sale_at_for(starts_at)
    schedule_mode == "relative" && starts_at ? starts_at - opens_days_before.days : nil
  end

  # When online sales close for a show that starts at `starts_at`.
  def off_sale_at_for(starts_at)
    starts_at && starts_at - online_close_minutes.minutes
  end


  # What the Seating tab has chosen for every date: :general, :default (each
  # date on its room's default chart), one of its room's charts, or nil when
  # it has never chosen, so each date sells the way its room does.
  def seating_choice
    return :general if seating_mode == "general"
    return seat_chart if seat_chart

    seating_mode.present? ? :default : nil
  end

  # The chart it chose for its dates in its room: one of the room's charts,
  # or whichever chart is the room's default. Nil when it sells general
  # admission or has never chosen.
  def chosen_chart
    case seating_choice
    when :general, nil then nil
    when :default
      room = TicketSet.room_for(production)
      room && RoomTicketingSetting.find_by(location_space_id: room.id)&.default_seat_chart
    else seat_chart
    end
  end

  # The charts this production's ticket types sell from, to set prices on:
  # the chart each of its dates sells on (for the dates that take its ticket
  # types), and the chart it chose.
  def charts_in_play
    charts = production.ticket_listings.includes(show: :location).select { |listing| listing.inherits_tiers? && listing.seated? }.map(&:effective_seat_chart)
    (charts << chosen_chart).compact.uniq.sort_by(&:name)
  end

  private

  def page_key_is_free
    taken = RESERVED_PAGE_KEYS.include?(page_key) ||
            organization.productions.where.not(id: production_id).exists?(public_key: page_key) ||
            ProductionTicketing.where(organization_id: organization_id).where.not(id: id).exists?(page_key: page_key) ||
            organization.ticket_listings.exists?(slug: page_key)
    errors.add(:base, "That address is already taken by another page.") if taken
  end

  def keep_old_page_key
    was = page_key_was
    self.old_page_keys = (Array(old_page_keys) + [ was ]).compact.uniq - [ page_key ]
  end

  def production_belongs_to_organization
    errors.add(:production, "belongs to another organization") if production && organization && production.organization_id != organization_id
  end
end
