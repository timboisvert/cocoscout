# frozen_string_literal: true

module VenuesHelper
  VENUE_STATES = [
    [ "United States", %w[AL AK AZ AR CA CO CT DE DC FL GA HI ID IL IN IA KS KY LA ME MD MA MI MN MS MO MT NE NV NH NJ NM NY NC ND OH OK OR PA RI SC SD TN TX UT VT VA WA WV WI WY] ],
    [ "Canada", %w[AB BC MB NB NL NT NS NU ON PE QC SK YT] ]
  ].freeze

  # A row in superadmin's Joined list: "Also called X and Y. 10 locations from
  # 9 organizations." for the joins made when venues became shared, and what
  # moved for one a person made.
  def venue_join_words(joins, names)
    first = joins.first
    return "A room at #{first.kept.venue.name}. Also called #{names.to_sentence}." if first.room?

    also = "Also called #{names.to_sentence}." if names.any?
    used = if first.automatic?
      here = first.kept.locations
      "#{pluralize(here.count, 'location')} from #{pluralize(here.distinct.count(:organization_id), 'organization')}." if here.any?
    else
      moved = { "locations" => "location", "mics" => "open mic", "outside_shows" => "show a performer added" }
              .filter_map { |table, word| [ joins.sum { |join| join.rows_moved(table) }, word ] }.reject { |count, _| count.zero? }
      moved.any? ? "#{moved.map { |count, word| word == 'show a performer added' && count > 1 ? "#{count} shows performers added" : pluralize(count, word) }.to_sentence} moved." : "Nothing used it, so nothing moved."
    end
    [ also, used ].compact.join(" ").presence || "#{pluralize(joins.size, 'other record')} of the same venue."
  end

  def venue_state_options = VENUE_STATES.flat_map(&:last)
end
