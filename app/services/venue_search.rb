# frozen_string_literal: true

# The shared venues a name finds, as someone types it: for an organization
# adding a location and a performer adding a show. The ones near them come
# first. A home never comes up (Venue.shared), whoever is asking.
class VenueSearch
  LIMIT = 6

  # near: anything with a city and a state (the organization's default
  # location), or nil.
  def initialize(query, near: nil)
    @query = query.to_s.squish.first(80)
    @near = near
  end

  def results
    words = VenueWords.words_of(@query)
    return [] if words.join.length < 2

    found = candidates(words).select { |venue| matches?(venue, words) }
    found.sort_by { |venue| [ rank(venue, words), near_rank(venue), venue.name.downcase ] }.first(LIMIT)
  end

  private

  # Any of the words somewhere in its names or its address; all of them is
  # checked below, where accents and "&" read the same.
  def candidates(words)
    longest = words.reject { |word| word == "and" }.max_by(&:length) || words.first
    like = "%#{Venue.sanitize_sql_like(longest.first(5))}%"
    Venue.shared.where("LOWER(venues.name) LIKE :like OR LOWER(ARRAY_TO_STRING(venues.also_called, ' ')) LIKE :like OR " \
                       "LOWER(venues.address1) LIKE :like OR LOWER(venues.city) LIKE :like", like: like).limit(400).to_a
  end

  def matches?(venue, words)
    known = (venue.names + [ venue.address1, venue.city ]).flat_map { |text| VenueWords.words_of(text) }
    words.all? { |word| known.any? { |one| one.start_with?(word) } }
  end

  def rank(venue, words)
    typed = words.join(" ")
    keys = venue.names.map { |name| VenueWords.words_of(name).join(" ").delete_prefix("the ") }
    if keys.any? { |key| key == typed } then 0
    elsif keys.any? { |key| key.start_with?(typed.delete_prefix("the ")) } then 1
    else 2
    end
  end

  def near_rank(venue)
    return 2 if @near.nil?
    return 0 if venue.state == @near.state && venue.city.to_s.casecmp?(@near.city.to_s)

    venue.state == @near.state ? 1 : 2
  end
end
