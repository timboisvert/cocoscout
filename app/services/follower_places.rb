# frozen_string_literal: true

# Where the people following an organization joined its list, as a short
# list of places: its checkout, its sign-up page, its ticket page, added by
# hand, a spreadsheet, and so on. Each follower is counted once, in the
# first place they arrived (their earliest FollowerSource), the same rule
# FollowerGrowth uses. A follower with no source was added by hand before
# sources were kept.
#
# Read by the Followers page ("Where people join your list" and its "Joined
# from" filter) and the home's one line about its newest followers.
class FollowerPlaces
  # key => what the place is called, how a count of people reads after its
  # number (one person, several), and the FollowerSource kinds in it.
  Place = Struct.new(:key, :label, :one, :many, :kinds)

  PLACES = [
    Place.new("checkout", "Your checkout", "joined at your checkout", "joined at your checkout", %w[checkout]),
    Place.new("signup", "Your sign-up page", "joined on your sign-up page", "joined on your sign-up page", %w[signup]),
    Place.new("page", "Your ticket page", "joined on your ticket page", "joined on your ticket page", %w[page]),
    Place.new("course", "Your course sign-up pages", "joined while signing up for a course", "joined while signing up for a course", %w[course]),
    Place.new("hand", "Added by hand", "was added by hand", "were added by hand", %w[manual paste contacts added_by_share]),
    Place.new("upload", "A spreadsheet", "came from a spreadsheet", "came from a spreadsheet", %w[upload]),
    Place.new("tool", "A connected tool", "was added by a connected tool", "were added by a connected tool", %w[api]),
    Place.new("others", "Another organization's ticket sales", "joined through another organization's ticket sales",
              "joined through another organization's ticket sales", %w[shared])
  ].index_by(&:key).freeze

  def self.place(key) = PLACES[key.to_s]

  def self.place_for_kind(kind)
    PLACES.values.find { |place| place.kinds.include?(kind.to_s) } || PLACES["hand"]
  end

  def initialize(organization)
    @organization = organization
  end

  # Everyone following now: subscribed, and on one of its lists.
  def following
    @following ||= FollowerGrowth.new(@organization).following.subscribed
  end

  # { place key => people }, only the places anyone joined from, most first.
  def counts(scope = following)
    by_kind = FollowerSource.from(firsts(scope), :firsts).group("firsts.kind").count
    result = Hash.new(0)
    by_kind.each { |kind, people| result[self.class.place_for_kind(kind).key] += people }
    unsourced = scope.count - by_kind.values.sum
    result["hand"] += unsourced if unsourced.positive?
    result.select { |_, people| people.positive? }.sort_by { |key, people| [ -people, PLACES.keys.index(key) ] }.to_h
  end

  # The followers in `scope` who joined at one place.
  def joined_at(key, scope = following)
    place = self.class.place(key)
    return scope unless place

    ids = FollowerSource.from(firsts(scope), :firsts).where("firsts.kind IN (?)", place.kinds).select("firsts.follower_id")
    joined = scope.where(id: ids)
    place.key == "hand" ? joined.or(scope.where.not(id: FollowerSource.select(:follower_id))) : joined
  end

  # "29 joined at your checkout, 6 joined on your sign-up page, and 3 were
  # added by hand", for a set of followers.
  def sentence(scope)
    counts(scope).map do |key, people|
      place = self.class.place(key)
      "#{ActiveSupport::NumberHelper.number_to_delimited(people)} #{people == 1 ? place.one : place.many}"
    end.to_sentence
  end

  # The same, as a whole sentence about a set of followers. `who` finishes
  # "the 38 people ...": "who joined in the last 30 days", "following you".
  #   "Of the 38 people who joined in the last 30 days, 29 joined at your
  #    checkout, 6 joined on your sign-up page, and 3 were added by hand."
  #   "All 38 people who joined in the last 30 days joined at your checkout."
  #   "The one person who joined in the last 30 days was added by hand."
  # nil when the set is empty.
  def story(scope, who)
    found = counts(scope)
    total = found.values.sum
    return nil if total.zero?

    number = ActiveSupport::NumberHelper.number_to_delimited(total)
    if total == 1
      "The one person #{who} #{self.class.place(found.keys.first).one}."
    elsif found.size == 1
      "All #{number} people #{who} #{self.class.place(found.keys.first).many}."
    else
      "Of the #{number} people #{who}, #{sentence(scope)}."
    end
  end

  private

  # Each follower's earliest source: (follower_id, kind).
  def firsts(scope)
    FollowerSource.where(follower_id: scope.select(:id))
                  .select("DISTINCT ON (follower_sources.follower_id) follower_sources.follower_id, follower_sources.kind")
                  .order(Arel.sql("follower_sources.follower_id, follower_sources.occurred_at, follower_sources.id"))
  end
end
