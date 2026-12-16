# frozen_string_literal: true

# What the other organizations at a venue answered about its accessibility,
# for one that has not answered itself (Tim, 2026-12-16: "Yes, share them").
# Read live, never copied: a changed answer changes everywhere.
#
# - Someone's home is nobody else's, so nothing is shared there.
# - "Ask us" is about one organization, so it is never passed on. Neither are
#   who to ask and the guide's own words.
# - When two organizations disagree, the answer is left out: nobody is told a
#   way in is step-free on a guess.
class VenueAccessAnswers
  def initialize(location, room = nil)
    @location = location
    @room = room
  end

  # The record that applies, or nil: about this room by its shared name, else
  # about the venue.
  def [](key)
    about_the_room = room_answers[key.to_s]
    agreed(about_the_room || venue_answers[key.to_s])
  end

  private

  def agreed(answers)
    return if answers.blank? || answers.map(&:answer).uniq.many?

    answers.max_by(&:updated_at)
  end

  def others
    venue = @location.venue
    return Location.none if venue.nil? || venue.private_home?

    Location.active.not_joined.where(venue_id: venue.id).where.not(organization_id: @location.organization_id)
  end

  def venue_answers = @venue_answers ||= given("Location", others.select(:id))

  def room_answers
    @room_answers ||= if @room&.venue_room_id
      given("LocationSpace", LocationSpace.where(location_id: others.select(:id), venue_room_id: @room.venue_room_id).select(:id))
    else
      {}
    end
  end

  def given(type, ids) = AccessAnswer.where(owner_type: type, owner_id: ids, answer: %w[yes no]).group_by(&:feature_key)
end
