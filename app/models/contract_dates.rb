# frozen_string_literal: true

# The dates a contract has something on, for the Contracts page: each booked
# room's night (a SpaceRental), with the kind of event it is and the room, or,
# for a contract that booked no room, its production's own dates. Never the
# contract's start and end: Tim, 2026-12-11, "I don't care about the duration
# of the contract ... I care about the dates that they have things."
#
#   dates = ContractDates.for(contracts)   # { contract_id => [Entry, ...] }, by time
#
# A fixed number of queries for any number of contracts.
class ContractDates
  Entry = Data.define(:at, :event_type, :room) do
    def date = at.to_date
  end

  # One color per kind of event, the same families the app's event badges use
  # (ApplicationHelper#event_type_badge_classes), so a dot reads like a badge.
  # Open mics get their own, where the badges fold them into a show's pink.
  DOT_CLASSES = {
    "show" => "bg-pink-500",
    "rehearsal" => "bg-blue-500",
    "meeting" => "bg-green-500",
    "class" => "bg-purple-500",
    "workshop" => "bg-amber-500",
    "open_mic" => "bg-teal-500"
  }.freeze
  OTHER_DOT_CLASS = "bg-gray-500"

  def self.dot_class(event_type)
    DOT_CLASSES.fetch(event_type.to_s, OTHER_DOT_CLASS)
  end

  # The word for a kind of event; a booking with no event on it says so.
  def self.label(event_type)
    return "Booking" if event_type.blank?

    EventTypes.labels[event_type.to_s] || event_type.to_s.humanize
  end

  def self.for(contracts)
    new(Array(contracts)).to_h
  end

  def initialize(contracts)
    @contracts = contracts
  end

  def to_h
    by_contract = Hash.new { |h, k| h[k] = [] }
    return by_contract if @contracts.empty?

    ids = @contracts.map(&:id)
    rentals = SpaceRental.where(contract_id: ids).includes(:location, :location_space).to_a
    shows_by_rental = Show.where(space_rental_id: rentals.map(&:id))
                          .pluck(:space_rental_id, :event_type, :canceled)
                          .group_by(&:first)

    rentals.each do |rental|
      shows = shows_by_rental[rental.id] || []
      live = shows.reject { |_, _, canceled| canceled }
      # A night whose every event was canceled isn't a date any more.
      next if shows.any? && live.empty?

      by_contract[rental.contract_id] << Entry.new(
        at: rental.event_starts_at || rental.starts_at,
        event_type: live.first&.second,
        room: rental.location_space&.name || rental.location&.name
      )
    end

    # A contract with no room booked: its production's dates, when the
    # production is this contract's alone (Contract#contract_shows).
    roomless = @contracts.reject { |c| by_contract.key?(c.id) || c.production_id.blank? }
    if roomless.any?
      production_ids = roomless.map(&:production_id).uniq
      shared = Contract.where(production_id: production_ids).group(:production_id).count
      owned = roomless.select { |c| shared[c.production_id].to_i <= 1 }
      shows = Show.where(production_id: owned.map(&:production_id), canceled: false)
                  .includes(:location, :location_space)
                  .group_by(&:production_id)
      owned.each do |contract|
        (shows[contract.production_id] || []).each do |show|
          by_contract[contract.id] << Entry.new(
            at: show.date_and_time,
            event_type: show.event_type,
            room: show.location_space&.name || show.location&.name
          )
        end
      end
    end

    by_contract.each_value { |entries| entries.sort_by!(&:at) }
    by_contract
  end
end
