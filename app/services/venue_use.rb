# frozen_string_literal: true

# How much each of several venues is used, counted together for a list:
# "1 organization, 9 shows, 1 open mic", or "Not used".
class VenueUse
  Counts = Data.define(:organizations, :shows, :mics, :added) do
    def words
      parts = [ [ organizations, "organization" ], [ shows, "show" ], [ mics, "open mic" ] ].filter_map { |count, word| say(count, word) if count.positive? }
      parts << (added == 1 ? "1 show a performer added" : "#{say(added, 'show')} performers added") if added.positive?
      parts.join(", ").presence || "Not used"
    end

    def total = organizations + shows + mics + added

    private

    def say(count, word) = "#{ActiveSupport::NumberHelper.number_to_delimited(count)} #{word.pluralize(count)}"
  end

  def initialize(venue_ids)
    ids = Array(venue_ids).uniq
    here = Location.not_joined.where(venue_id: ids)
    @organizations = here.group(:venue_id).distinct.count(:organization_id)
    @shows = Show.joins(:location).merge(here).group("locations.venue_id").count
    @mics = Mic.where(venue_id: ids).group(:venue_id).count
    @added = OutsideShow.where(venue_id: ids).group(:venue_id).count
  end

  def [](id)
    Counts.new(organizations: @organizations[id].to_i, shows: @shows[id].to_i, mics: @mics[id].to_i, added: @added[id].to_i)
  end
end
