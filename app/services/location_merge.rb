# frozen_string_literal: true

# One organization had a venue in its locations twice. Its two locations
# become one: its shows, bookings, rooms, house roles, auditions, register
# days, and saved contracts are at the one kept. The other stays in the
# database, in no list, so the join can be undone. Only ever part of joining
# two venues (VenueMerge).
class LocationMerge
  MOVES = [
    %w[shows location_id], %w[space_rentals location_id], %w[house_roles location_id], %w[audition_sessions location_id],
    %w[register_days location_id], %w[ticket_orders told_location_id], %w[first_setups location_id]
  ].freeze
  ROOM_MOVES = [
    %w[shows location_space_id], %w[space_rentals location_space_id], %w[ticket_orders told_location_space_id], %w[ticket_sets location_space_id]
  ].freeze
  # A room with either of these is kept as a room of its own.
  ROOM_KEEPS = [ %w[seat_charts location_space_id], %w[room_ticketing_settings location_space_id] ].freeze
  # Handled on their own.
  OTHERWISE = [ %w[location_spaces location_id], %w[locations joined_into_id] ].freeze
  # Stripe's and Square's own numbers, not ours.
  NOT_OURS = [ %w[organizations stripe_terminal_location_id], %w[register_days external_location_id] ].freeze
  # Saved data that holds a location's or a room's number.
  SAVED = [
    %w[Contract draft_data], %w[ContractVersion staged_amendment], %w[ContractVersion deal_snapshot],
    %w[CourseRegistration told_sessions], %w[DateChange move], %w[DateChange undo]
  ].freeze
  ROOM_NAMES = %w[location_space_id space_id].freeze

  # The one to keep first: in use before archived, then the one with more shows.
  def self.order(one, other)
    [ one, other ].sort_by { |location| [ location.archived? ? 1 : 0, -location.shows.count, location.id ] }
  end

  # Every column that names a location, then every one that names a room.
  def self.columns(word = "location", table = "locations")
    connection = ActiveRecord::Base.connection
    connection.tables.flat_map do |name|
      named = connection.columns(name).select { |column| column.name == "#{word}_id" || column.name.end_with?("_#{word}_id") }.map(&:name)
      keyed = connection.foreign_keys(name).select { |key| key.to_table == table }.map(&:column)
      (named | keyed).map { |column| [ name, column ] }
    end
  end

  def initialize(gone, into:, moves:)
    @gone = gone
    @kept = into
    @moves = moves
  end

  def call
    refuse_what_it_does_not_know
    join_rooms
    MOVES.each { |table, column| @moves.rows(table, column, @gone.id, @kept.id) }
    saved(%w[location_id], @gone.id, @kept.id)
    register_map
    answers
    own_things
    @kept
  end

  private

  def refuse_what_it_does_not_know
    unknown = self.class.columns - MOVES - OTHERWISE - NOT_OURS
    unknown += self.class.columns("location_space", "location_spaces") - ROOM_MOVES - ROOM_KEEPS
    return if unknown.empty?

    raise VenueMerge::Refused, "#{@gone.organization.name} has both in its locations, and a join doesn't know what to do with " \
                               "#{unknown.map { |table, _| table.humanize.downcase }.uniq.to_sentence}. Nothing was changed."
  end

  def join_rooms
    here = @kept.location_spaces.to_a
    @gone.location_spaces.order(:id).each do |room|
      same = here.find { |other| VenueWords.room_key(other.name) == VenueWords.room_key(room.name) }
      # Both with a seat chart of their own: both rooms stay.
      if same && ROOM_KEEPS.none? { |table, column| used?(table, column, room.id) }
        ROOM_MOVES.each { |table, column| @moves.rows(table, column, room.id, same.id) }
        saved(ROOM_NAMES, room.id, same.id)
      else
        @moves.fields(room, "location_id" => @kept.id, "default" => false)
      end
    end
  end

  def used?(table, column, id)
    at = Arel::Table.new(table)
    ActiveRecord::Base.connection.select_value(at.project(Arel.star.count).where(at[column].eq(id))).to_i.positive?
  end

  def saved(names, from, to)
    SAVED.each { |model, column| @moves.json(model.constantize, column, names, from, to) }
  end

  # Square's locations, each matched to one of ours.
  def register_map
    Integration.where(organization_id: @gone.organization_id).find_each do |integration|
      map = integration.location_map
      next unless map.value?(@gone.id.to_s) || map.value?(@gone.id)

      changed = map.transform_values { |value| value.to_s == @gone.id.to_s ? (value.is_a?(String) ? @kept.id.to_s : @kept.id) : value }
      @moves.fields(integration, "settings" => integration.settings.merge("location_map" => changed))
    end
  end

  # The kept one's accessibility answers stand; it takes the other's only
  # where it has none at all.
  def answers
    return if @kept.access_answers.exists?

    @moves.rows("access_answers", "owner_id", @gone.id, @kept.id, type: %w[owner_type Location])
    guide = %w[access_email access_phone access_guide_title access_guide_intro access_guide_closing]
    @moves.fields(@kept, guide.select { |field| @kept[field].blank? && @gone[field].present? }.index_with { |field| @gone[field] })
  end

  def own_things
    notes = [ @kept.notes, @gone.notes ].compact_blank.uniq.join("\n\n").presence
    default = @kept.default? || @gone.default?
    @moves.fields(@gone, "joined_into_id" => @kept.id, "default" => false)
    @moves.fields(@kept, "notes" => notes, "default" => default)
  end
end
