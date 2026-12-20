# frozen_string_literal: true

# A ticket set (Tim, 2026-12-08): ticket types an organization sells the same
# way again and again, saved under a name of its own choosing, with a room
# when the set is for one. A production's Tickets tab and a contract's
# Tickets step start from a set. The rows are copied, never linked: changing
# or removing a set changes nothing that started from it.
#
# A set is for general admission, or for seats on one chart (Tim,
# 2026-12-10: "a ticket set for that chart"). A set for a chart also keeps
# the rows each ticket type covers on it (zone_map, the painter's shape,
# Ticketing::ZoneMap, by the set's own type ids), is made and changed on its
# own page, is offered only where that chart sells, and paints the
# production that starts from it. Each chart has one default ticket set
# (SeatChart#default_ticket_set), offered first.
class TicketSet < ApplicationRecord
  belongs_to :organization
  belongs_to :location_space, optional: true
  belongs_to :seat_chart, optional: true
  has_many :types, -> { order(:position, :id) }, class_name: "TicketSetType", dependent: :destroy, inverse_of: :ticket_set
  has_many :production_ticketings, dependent: :nullify
  accepts_nested_attributes_for :types, allow_destroy: true

  # A set for a chart is for the chart's room.
  before_validation { self.location_space = seat_chart.location_space if seat_chart }
  # The charts it is or was for keep a default set that is one of theirs.
  after_save { SeatChart.where(id: [ seat_chart_id, seat_chart_id_before_last_save ].compact.uniq).find_each(&:settle_default_ticket_set!) }
  after_destroy { seat_chart&.settle_default_ticket_set! }

  normalizes :name, with: ->(name) { name.to_s.squish }
  validates :name, presence: true, length: { maximum: 80 }, uniqueness: { scope: :organization_id, case_sensitive: false }
  validate :room_is_the_organizations
  validate :chart_is_the_organizations

  scope :by_name, -> { order(Arel.sql("lower(ticket_sets.name)")) }

  # What a ticket type and a set's type are compared and copied by.
  COPIED = %i[name description price_cents quantity sells_at admits].freeze

  def plain_types = types.reject(&:bundle?)
  def bundle_types = types.select(&:bundle?)

  # The seats the set sells; nil when a type has no limit.
  def seat_count
    counts = plain_types.map(&:quantity)
    counts.any?(&:nil?) || counts.empty? ? nil : counts.sum
  end

  # Every type's price is in the set (none is left for the production).
  def priced? = types.none? { |type| type.price_cents.nil? }

  # Every seat sold at its type's price, before fees and tax; nil when a
  # price or a count is missing.
  def full_house_cents
    return nil unless seat_count && plain_types.none? { |type| type.price_cents.nil? }

    plain_types.sum { |type| type.quantity * type.price_cents }
  end

  # The room's seats the set leaves out; nil without a room, a capacity, or a count.
  def seats_left_over
    capacity = location_space&.capacity.to_i
    return nil unless capacity.positive? && seat_count

    [ capacity - seat_count, 0 ].max
  end

  # The set's types as unsaved ticket types for a production's or a date's
  # Tickets form: plain types first, then bundles, each bundle naming the
  # type it admits (the form sends "new:General"; the save resolves it).
  def rows
    (plain_types + bundle_types).each_with_index.map do |type, i|
      { name: type.name, description: type.description, price_cents: type.price_cents, quantity: type.quantity, sells_at: type.sells_at,
        admits: type.admits, position: i, bundle_of_name: type.bundle_of&.name }
    end
  end

  # A contract's Tickets step holds a name, a price, and seats for each
  # tier, so that is what a set gives it: its plain types.
  def contract_tiers
    plain_types.map { |type| { name: type.name, price: (type.price_cents.to_i / 100.0), quantity: type.quantity } }
  end

  # The production's ticket types are still what the set gave it. A price
  # the set leaves empty is the production's to enter, so it never counts.
  def same_as?(setup)
    mine = signature(types.map { |type| [ type, type.bundle_of&.name ] })
    theirs = signature(setup.ticket_tiers.select { |tier| tier.live? }.map { |tier| [ tier, tier.bundle_of&.name ] })
    return false unless mine.size == theirs.size

    mine.zip(theirs).all? do |a, b|
      a.except(:price_cents) == b.except(:price_cents) && (a[:price_cents].nil? || a[:price_cents] == b[:price_cents])
    end
  end

  # A production with no ticket types yet starts from this set: its types
  # as they are (bundles after the types they admit), and the set remembered.
  def start!(setup)
    transaction do
      plain, bundles = rows.partition { |row| row[:bundle_of_name].blank? }
      made = plain.to_h { |row| [ row[:name], setup.ticket_tiers.create!(row.except(:bundle_of_name)) ] }
      bundles.each do |row|
        base = made[row[:bundle_of_name]] or next
        setup.ticket_tiers.create!(row.except(:bundle_of_name).merge(bundle_of: base))
      end
      setup.update!(ticket_set: self)
    end
  end

  # ---- The rows each type covers on the set's chart ----

  # One of the set's types, as the price painter reads a ticket type
  # (manage/ticketing/zone_painter).
  PainterType = Struct.new(:id, :name, :price_cents, :good_in_tier_ids) do
    def lower_price? = good_in_tier_ids.any?
  end

  def painter_types
    good = zone_map["good_in"].to_h
    plain_types.select(&:persisted?).map { |type| PainterType.new(type.id, type.name, type.price_cents, Array(good[type.id.to_s]).map(&:to_i)) }
  end

  # What the painter is given: Ticketing::ZoneMap's shape, by type id.
  def painter_map
    { "owners" => zone_map["owners"].to_h, "good_in" => zone_map["good_in"].to_h.transform_values { |ids| Array(ids).map(&:to_i) } }
  end

  # The chart's default ticket set.
  def chart_default? = seat_chart.present? && seat_chart.default_ticket_set_id == id

  # Every seat and standing place of the chart at its type's price, when the
  # set is painted and every owning type has a price.
  def chart_full_house_cents
    return nil unless painted?

    prices = plain_types.to_h { |type| [ type.id.to_s, type.price_cents ] }
    owners = zone_map["owners"].to_h
    return nil if owners.keys.any? { |id| prices[id].nil? }

    sections = seat_chart.sections.includes(:seats).index_by { |section| section.id.to_s }
    owners.sum do |id, parts|
      parts.sum do |section_id, rows|
        section = sections[section_id] or next 0
        next prices[id] * section.standing_capacity.to_i if section.standing?

        live = section.seats.reject(&:killed)
        prices[id] * (rows == "all" ? live.size : live.count { |seat| rows.include?(seat.row_label) })
      end
    end
  end

  # A painted map from the set's own page, kept only as far as it is true:
  # the set's plain types, the chart's sections and rows, one owner for a
  # row (the first type wins), and a lower price owning nothing. With no
  # chart there is nothing to keep. Also run after any save, so a type or a
  # chart that went takes its rows with it.
  def take_map!(map)
    return (update!(zone_map: {}) unless zone_map.blank?) unless seat_chart

    map = map.to_h
    plain = types.reload.reject(&:bundle?)
    ids = plain.map(&:id)
    lower = map["good_in"].to_h.filter_map do |id, others|
      others = Array(others).map(&:to_i) & (ids - [ id.to_i ])
      [ id.to_s, others ] if ids.include?(id.to_i) && others.any?
    end.to_h
    # A lower price is good only in the seats of a type that owns some.
    lower = lower.transform_values { |others| others.reject { |other| lower.key?(other.to_s) } }.select { |_, others| others.any? }
    rows_by_section = seat_chart.sections.includes(:seats).to_h { |section| [ section.id, section.seats.map(&:row_label).uniq ] }
    claimed = Hash.new { |hash, key| hash[key] = Set.new }
    owners = {}
    plain.each do |type|
      next if lower.key?(type.id.to_s)

      parts = map["owners"].to_h[type.id.to_s].to_h.filter_map do |section_id, rows|
        all = rows_by_section[section_id.to_i] or next
        wanted = (rows == "all" || all.empty? ? all : Array(rows).map(&:to_s) & all) - claimed[section_id.to_i].to_a
        next if all.empty? ? claimed[section_id.to_i].include?(:area) : wanted.empty?

        all.empty? ? claimed[section_id.to_i] << :area : claimed[section_id.to_i].merge(wanted)
        [ section_id.to_s, all.empty? || wanted.sort == all.sort ? "all" : wanted ]
      end.to_h
      owners[type.id.to_s] = parts if parts.any?
    end
    kept = owners.empty? && lower.empty? ? {} : { "owners" => owners, "good_in" => lower }
    update!(zone_map: kept) unless kept == zone_map
  end

  # The map by type name, and back to this set's own type ids: how rows go
  # from a production to a set, from a set to its copy, and to a production.
  def named_map
    names = plain_types.to_h { |type| [ type.id.to_s, type.name ] }
    { "owners" => zone_map["owners"].to_h.filter_map { |id, parts| [ names[id], parts ] if names[id] }.to_h,
      "good_in" => zone_map["good_in"].to_h.filter_map { |id, others| [ names[id], Array(others).filter_map { |other| names[other.to_s] } ] if names[id] }.to_h }
  end

  def take_named_map!(named)
    ids = types.reload.reject(&:bundle?).reverse.to_h { |type| [ type.name, type.id ] }
    take_map!("owners" => named["owners"].to_h.filter_map { |name, parts| [ ids[name].to_s, parts ] if ids[name] }.to_h,
              "good_in" => named["good_in"].to_h.filter_map { |name, others| [ ids[name].to_s, Array(others).filter_map { |other| ids[other] } ] if ids[name] }.to_h)
  end

  # A production with no ticket held starts over from this set: the ticket
  # types it has go, the set's take their place, and the rows the set covers
  # on its chart are painted.
  def restart!(setup)
    transaction do
      # The one Pay what you can ticket, put away, is kept for switching back.
      setup.ticket_tiers.reload.reject(&:pay_what_you_can?).sort_by { |tier| tier.bundle? ? 0 : 1 }.each(&:destroy!)
      start!(setup.reload)
      paint!(setup.reload)
    end
  end

  # The sets saved for a chart, with the rows each ticket type covers on
  # it: the chart's default ticket set first.
  def self.for_chart(chart)
    where(seat_chart_id: chart.id).includes(:location_space, types: :bundle_of).by_name.select(&:painted?)
                                  .sort_by { |set| set.id == chart.default_ticket_set_id ? 0 : 1 }
  end

  # A line for a picker: "General $25.00, VIP Front Row $40.00, and 4-pack $80.00".
  def summary
    (plain_types + bundle_types).map { |type| "#{type.name} #{ActiveSupport::NumberHelper.number_to_currency(type.price_cents.to_i / 100.0)}" }.to_sentence
  end

  # A copy under another name, to change into the next set.
  def copy!(name)
    TicketSet.transaction do
      set = organization.ticket_sets.create!(name: name, location_space: location_space, seat_chart: seat_chart)
      set.take_types!(types.map { |type| COPIED.index_with { |key| type.public_send(key) }.merge(position: type.position, bundle_of_name: type.bundle_of&.name) })
      set.take_named_map!(named_map)
      set
    end
  end

  # A set holds fixed-price ticket types, so a production priced Pay what
  # you can neither saves one nor starts from one.
  def self.pay_what_you_can?(setup)
    setup.ticket_tiers.any? { |tier| tier.live? && tier.pay_what_you_can? }
  end

  # A production's ticket types, saved as a set.
  def self.from_setup!(setup, name:, room: nil)
    transaction do
      tiers = setup.ticket_tiers.select { |tier| tier.live? && !tier.pay_what_you_can? }
      chart, map = painted_by(setup, tiers)
      set = setup.organization.ticket_sets.create!(name: name, location_space: room, seat_chart: chart)
      set.take_types!(tiers.map { |tier| COPIED.index_with { |key| tier.public_send(key) }.merge(position: tier.position, bundle_of_name: tier.bundle_of&.name) })
      set.take_named_map!(map)
      set
    end
  end

  # The rows a production's types cover on its chart, by type name (the
  # painter's map, Ticketing::ZoneMap), when it sells on one chart.
  def self.painted_by(setup, tiers)
    charts = setup.charts_in_play
    return [ nil, {} ] unless charts.one?

    plain = tiers.reject(&:bundle?)
    names = plain.to_h { |tier| [ tier.id, tier.name ] }
    sections = charts.first.sections.map { |section| section.id.to_s }
    map = Ticketing::ZoneMap.read(plain)
    owners = map["owners"].filter_map { |id, parts| [ names[id.to_i], parts.slice(*sections) ] if parts.slice(*sections).any? }.to_h
    return [ nil, {} ] if owners.empty?

    good = map["good_in"].filter_map { |id, ids| [ names[id.to_i], ids.filter_map { |other| names[other] } ] if ids.any? }.to_h
    [ charts.first, { "owners" => owners, "good_in" => good } ]
  end

  # The set keeps rows painted on a chart.
  def painted? = seat_chart.present? && zone_map["owners"].present?

  # A production that started from this set and sells on the set's chart is
  # painted the way the set was, while none of its types has rows yet.
  def paint!(setup)
    return false unless painted? && setup.charts_in_play.include?(seat_chart)

    tiers = setup.ticket_tiers.reload.select { |tier| tier.live? && !tier.bundle? }.sort_by { |tier| [ tier.position, tier.id ] }
    return false if tiers.empty? || tiers.any? { |tier| tier.zones.exists? || tier.good_in_tier_ids.any? }

    # The set's types and the production's meet by name.
    by_name = tiers.reverse.index_by(&:name)
    named = named_map
    owners = named["owners"].filter_map { |name, parts| [ by_name[name].id.to_s, parts ] if by_name[name] }.to_h
    good = named["good_in"].filter_map { |name, names| [ by_name[name].id.to_s, names.filter_map { |other| by_name[other]&.id } ] if by_name[name] }.to_h
    return false if owners.empty?

    Ticketing::ZoneMap.save!(tiers, [ seat_chart ], "owners" => owners, "good_in" => good)
    true
  end

  # Rows (as #rows gives them) become this set's types: plain ones, then the bundles of them.
  def take_types!(rows)
    plain, bundles = rows.partition { |row| row[:bundle_of_name].blank? }
    made = plain.to_h { |row| [ row[:name], types.create!(row.except(:bundle_of_name)) ] }
    bundles.each do |row|
      base = made[row[:bundle_of_name]] or next
      types.create!(row.except(:bundle_of_name).merge(bundle_of: base))
    end
  end

  # The room a production plays in: the one most of its dates are in.
  def self.room_for(production)
    ids = production.shows.where(canceled: false).where.not(location_space_id: nil).group(:location_space_id).count
    id = ids.max_by { |_, count| count }&.first
    id && LocationSpace.find_by(id: id)
  end

  # The room a contract's nights are in: the one most of its bookings name
  # (a draft's bookings, else the dates it holds).
  def self.room_for_contract(contract)
    ids = Array(contract.draft_bookings).filter_map do |booking|
      next unless booking.respond_to?(:[])

      (booking["location_space_id"].presence || booking["space_id"].presence)&.to_i
    end
    ids = contract.space_rentals.where.not(location_space_id: nil).pluck(:location_space_id) if ids.empty?
    id = ids.tally.max_by { |_, count| count }&.first
    id && LocationSpace.find_by(id: id)
  end

  # The rooms a contract's nights are in: each booking's room, and every room
  # of the venue for a booking that takes the entire venue (a draft's
  # bookings, else the dates it holds).
  def self.room_ids_for_contract(contract)
    bookings = Array(contract.draft_bookings).select { |booking| booking.respond_to?(:[]) }.map do |booking|
      [ (booking["location_space_id"].presence || booking["space_id"].presence)&.to_i, booking["location_id"].presence&.to_i ]
    end
    bookings = contract.space_rentals.pluck(:location_space_id, :location_id) if bookings.empty?
    venues = bookings.filter_map { |room, venue| venue unless room }.uniq
    ids = bookings.filter_map(&:first)
    ids += LocationSpace.where(location_id: venues).pluck(:id) if venues.any?
    ids.uniq
  end

  # A contract's sets to start from: only the ones for the rooms it is
  # scheduling, then the ones for any room, each by name (Tim, 2026-12-10).
  # A contract with no room yet is offered every set that is not for a chart.
  def self.for_contract(contract)
    rooms = room_ids_for_contract(contract)
    sets = for_picker(contract.organization, room_for_contract(contract), charts: room_charts(rooms))
    return sets if rooms.empty?

    sets.select { |set| set.location_space_id.nil? || rooms.include?(set.location_space_id) }
  end

  # An organization's sets for a picker. A set for a chart is offered only
  # where that chart sells (charts), the chart's default ticket set first;
  # then the room's other sets, the ones for any room, and other rooms',
  # each by name.
  def self.for_picker(organization, room, charts: [])
    charts = Array(charts)
    defaults = charts.filter_map(&:default_ticket_set_id)
    organization.ticket_sets.includes(:location_space, :seat_chart, types: :bundle_of).by_name.to_a
                .select { |set| set.seat_chart_id.nil? || (charts.any? { |chart| chart.id == set.seat_chart_id } && set.painted?) }
                .sort_by do |set|
                  place = if set.seat_chart_id then defaults.include?(set.id) ? 0 : 1
                  elsif set.location_space_id && set.location_space_id == room&.id then 2
                  else set.location_space_id ? 4 : 3
                  end
                  [ place, set.name.downcase ]
                end
  end

  # The charts these rooms sell seats on by their own choice.
  def self.room_charts(room_ids)
    RoomTicketingSetting.where(location_space_id: room_ids).where.not(seating_mode: "general").includes(:default_seat_chart).filter_map(&:default_seat_chart)
  end

  # The charts a production sells seats on: the ones it has chosen or its
  # dates sell on, and before it has made any choice, its room's.
  def self.charts_selling(production)
    setup = production.production_ticketing
    charts = setup ? setup.charts_in_play : []
    return charts if charts.any? || setup&.seating_choice

    room = room_for(production)
    room ? room_charts([ room.id ]) : []
  end

  private

  def signature(pairs)
    pairs.sort_by { |row, _| [ row.position, row.id.to_i ] }.map do |row, base|
      COPIED.index_with { |key| row.public_send(key) }.merge(description: row.description.presence, base: base)
    end
  end

  def chart_is_the_organizations
    errors.add(:seat_chart, "isn't one of your seat charts") if seat_chart && seat_chart.organization_id != organization_id
  end

  def room_is_the_organizations
    return if location_space.nil? || location_space.location&.organization_id == organization_id

    errors.add(:location_space, "isn't one of your rooms")
  end
end
