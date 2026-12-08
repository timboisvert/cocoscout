# frozen_string_literal: true

module Ticketing
  # Prices painted onto a room (Tim, 2026-12-08): which ticket type owns
  # each row, table, and standing area of a chart, for a production's ticket
  # types or a date's own. A seat has one owner. A lower price (Student,
  # Senior) owns no seats; it is good in the zones of the types it names.
  #
  # The painter (zone_painter_controller.js) is given `read` and sends back
  # the same shape, which `save!` stores as TicketTierZone rows:
  #
  #   { "owners"  => { tier_id => { section_id => "all" | ["A", "B"] } },
  #     "good_in" => { tier_id => [tier_id, ...] } }
  class ZoneMap
    # A color for each ticket type, in its order on the page. Never pink
    # (a picked seat) or blue (a wheelchair space or companion seat).
    COLORS = %w[#7c3aed #d97706 #0d9488 #65a30d #c026d3 #ea580c #4f46e5 #ca8a04].freeze

    # The type that owns a seat among these: one whose own zone holds it,
    # before a lower price that is good there.
    def self.owner(tiers, seat)
      return nil unless seat

      tiers.reject(&:lower_price?).find { |tier| tier.sells_seat?(seat) } || tiers.find { |tier| tier.sells_seat?(seat) }
    end

    # tier id => its color.
    def self.colors(tiers)
      tiers.each_with_index.to_h { |tier, i| [ tier.id, COLORS[i % COLORS.size] ] }
    end

    # The painter's hidden field, read. Anything that is not a painted map
    # is nil, and nothing is saved from it.
    def self.parse(text)
      map = JSON.parse(text.to_s)
      map.is_a?(Hash) && map["owners"].is_a?(Hash) ? map : nil
    rescue JSON::ParserError
      nil
    end

    def self.read(tiers)
      owners = {}
      good = {}
      tiers.each do |tier|
        if tier.lower_price?
          good[tier.id.to_s] = tier.good_in_tier_ids.map(&:to_i) & tiers.map(&:id)
        else
          owners[tier.id.to_s] = tier.zone_parts.to_h { |part| [ part.seat_section_id.to_s, part.whole? ? "all" : part.row_labels ] }
        end
      end
      { "owners" => owners, "good_in" => good }
    end

    # Store a painted map for these types on these charts (a production's
    # dates can be in more than one room). A row two types claim goes to
    # the first; a section painted in every row is stored whole, so a row it
    # gains later sells too. Zones on any other chart are left alone.
    def self.save!(tiers, charts, map)
      map = map.to_h.with_indifferent_access
      owners = map[:owners].to_h
      good = map[:good_in].to_h
      rows_by_section = Array(charts).flat_map { |chart| chart.sections.includes(:seats).to_a }.to_h { |section| [ section.id, section.seats.map(&:row_label).uniq ] }
      claimed = Hash.new { |hash, key| hash[key] = Set.new }
      owning_ids = tiers.reject { |tier| Array(good[tier.id.to_s]).any? }.map(&:id)

      TicketTier.transaction do
        tiers.each do |tier|
          lower = Array(good[tier.id.to_s]).map(&:to_i) & (owning_ids - [ tier.id ])
          tier.zones.where(seat_section_id: rows_by_section.keys).delete_all
          unless lower.any?
            owners[tier.id.to_s].to_h.each do |section_id, rows|
              section_id = section_id.to_i
              all = rows_by_section[section_id] or next
              wanted = (rows == "all" || all.empty? ? all : Array(rows).map(&:to_s) & all) - claimed[section_id].to_a
              # A standing area has no rows: it is claimed whole, once.
              next if all.empty? ? claimed[section_id].include?(:area) : wanted.empty?

              all.empty? ? claimed[section_id] << :area : claimed[section_id].merge(wanted)
              tier.zones.create!(seat_section_id: section_id, row_labels: wanted.sort == all.sort ? [] : wanted)
            end
          end
          tier.update_columns(good_in_tier_ids: lower, updated_at: Time.current)
          tier.reload
        end
      end
    end

    # A full house at these prices, before fees: every seat and standing
    # place at its owner's price.
    def self.full_house_cents(tiers, chart)
      return 0 unless chart

      owning = tiers.reject(&:lower_price?)
      seats = chart.seats.where(killed: false).to_a
      seated = seats.sum { |seat| owning.find { |tier| tier.sells_seat?(seat) }&.price_cents.to_i }
      standing = chart.sections.select(&:standing?).sum do |area|
        owning.find { |tier| tier.zone_cover.key?(area.id) }&.price_cents.to_i * area.standing_capacity
      end
      seated + standing
    end

    # "Orchestra, rows A to C" and "Balcony, every row", for one type.
    def self.words(tier, chart = nil)
      return "A lower price, good in #{TicketTier.where(id: tier.good_in_tier_ids).order(:position, :id).map(&:name).to_sentence}" if tier.good_in_tier_ids.any?

      parts = tier.zone_parts
      return "No seats yet" if parts.empty?

      several = (chart || parts.first.seat_section.seat_chart).sections.size > 1
      parts.map { |part| part_words(part, several) }.to_sentence
    end

    def self.part_words(part, several)
      section = part.seat_section
      return section.name if section.standing?
      return several ? "#{section.name}, every #{section.tables? ? 'table' : 'row'}" : "Every #{section.tables? ? 'table' : 'row'}" if part.whole?

      all = section.rows.map(&:first)
      runs = part.row_labels.sort_by { |label| all.index(label) || all.size }.slice_when { |a, b| all.index(b) != all.index(a).to_i + 1 }
      noun = section.tables? ? "table" : "row"
      named = runs.map { |run| run.size > 2 ? "#{run.first} to #{run.last}" : run.to_sentence }
      many = part.row_labels.size > 1
      "#{section.name}, #{many ? noun.pluralize : noun} #{named.to_sentence}"
    end
  end
end
