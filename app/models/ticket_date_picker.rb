# frozen_string_literal: true

# Choosing a date on a production's ticket page and in the ticket card
# (embed.js data-view="card"), the design Tim chose on 2026-11-28
# (https://claude.ai/artifact/2SqEUain4GT5uXftN384wQ):
#
# - one date: no picker, just that date in a tile (never a word about how
#   many dates the show has, Tim 2026-11-28);
# - phones, small embeds and the card: month tabs and a sideways rail of day
#   tiles with each time inside its tile (tickets/date_picker/_rail);
# - the full page at desktop width: a month calendar (tickets/date_picker/_calendar).
#
# The page renders the rail and the calendar together and lets the width pick
# (under 640px the rail); the card is always the rail. Each time is a link to
# its date's page, so a date's address keeps working and choosing one updates
# the tickets below.
class TicketDatePicker
  # A production with more than this many dates, on more than one weekday,
  # gets "Only: Fris / Sats / Suns" chips on the rail.
  WEEKDAY_FILTER_AFTER = 30
  # How many of the soonest dates the calendar offers under the grid.
  NEXT_COUNT = 3
  # Monday first, so a Thursday-to-Sunday run reads Thurs, Fris, Sats, Suns.
  WEEKDAY_ORDER = [ 1, 2, 3, 4, 5, 6, 0 ].freeze
  WEEKDAY_PLURALS = %w[Suns Mons Tues Weds Thurs Fris Sats].freeze

  # One time on one day: a date (TicketListing) and how it's selling.
  # state: :open, :few (only a few left), :sold_out, or :closed (not selling
  # online right now: paused, at the door, or not on sale yet; note says which).
  Slot = Data.define(:listing, :starts_at, :state, :left, :note) do
    def sold_out? = state == :sold_out
    def few? = state == :few
    def open? = !sold_out?
    def bookable? = state == :open || state == :few

    def time_words
      starts_at.strftime("%-l:%M %p")
    end

    # "11 AM", "7:30 PM": what fits inside a day tile.
    def short_time_words
      time_words.sub(":00", "")
    end
  end

  Day = Data.define(:date, :slots) do
    def open_slots = slots.select(&:open?)
    def sold_out? = open_slots.empty?
  end

  Month = Data.define(:start, :days) do
    def key = start.strftime("%Y-%m")
    def show_count = days.sum { |day| day.slots.size }
  end

  # "1 show", "4 shows": a month's count always says the word (Tim,
  # 2026-11-28: show fewer months instead of shortening the label).
  def self.shows_label(count)
    "#{count} #{count == 1 ? 'show' : 'shows'}"
  end

  attr_reader :listings, :selected

  # listings: the production's dates on the page, soonest first. selected: the
  # chosen one. card: the ticket card, which is always the rail.
  def initialize(listings, selected:, card: false, at: Time.current)
    @listings = listings
    @selected = selected
    @card = card
    @at = at
  end

  # Which layouts the page renders: [:single] for one date; the card [:rail];
  # the full page [:rail, :calendar], the rail under 640px and the calendar above.
  def layouts
    return [ :single ] if listings.one?
    return [] if listings.empty?

    @card ? [ :rail ] : %i[rail calendar]
  end

  def slots
    @slots ||= begin
      counts = Ticketing::Inventory.counts_for(listings.map(&:id), at: @at)
      listings.map { |listing| slot_for(listing, counts[listing.id]) }
    end
  end

  def selected_slot
    slots.find { |slot| slot.listing == selected } || slots.first
  end

  def months
    @months ||= slots.group_by { |slot| slot.starts_at.to_date }
                     .map { |date, day_slots| Day.new(date: date, slots: day_slots) }
                     .group_by { |day| day.date.beginning_of_month }
                     .map { |start, days| Month.new(start: start, days: days) }
  end

  def selected_month
    months.find { |month| month.start == selected_slot.starts_at.to_date.beginning_of_month } || months.first
  end

  def selected_day
    selected_month.days.find { |day| day.date == selected_slot.starts_at.to_date }
  end

  # The weekdays to filter by (0 is Sunday), or none: only for a long run
  # on more than one weekday.
  def weekday_filters
    return [] unless listings.size > WEEKDAY_FILTER_AFTER

    days = slots.map { |slot| slot.starts_at.wday }.uniq
    days.size > 1 ? WEEKDAY_ORDER & days : []
  end

  def next_slots
    slots.select(&:bookable?).first(NEXT_COUNT)
  end

  private

  def slot_for(listing, counts)
    inventory = Ticketing::Inventory.new(listing, at: @at, counts: counts, tiers: listing.ticket_tiers.to_a)
    starts_at = listing.show.date_and_time
    return Slot.new(listing: listing, starts_at: starts_at, state: :sold_out, left: 0, note: "Sold out") if inventory.sold_out?

    note = ApplicationController.helpers.public_listing_note(listing, inventory, at: @at)
    left = inventory.remaining
    state = if note.nil? then :open
    elsif note == listing.low_stock_note(left) then :few
    else :closed
    end
    Slot.new(listing: listing, starts_at: starts_at, state: state, left: (left if state == :few), note: note)
  end
end
