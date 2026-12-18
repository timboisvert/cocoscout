# frozen_string_literal: true

# A pool's people as its page lists them, with what each does and is good for.
class TalentPoolRoster
  Row = Struct.new(:person, :does, :good_for, keyword_init: true)

  def initialize(pool)
    @pool = pool
    @organization = pool.organization
  end

  def rows = @rows ||= rows_for(@pool.people)
  def left_out = @left_out ||= rows_for(@pool.left_out_people)

  private

  def rows_for(scope)
    people = scope.includes(profile_headshots: { image_attachment: :blob }).sort_by { |person| person.name.to_s.downcase }
    ids = people.map(&:id)
    labels = CastingLabels.new(@organization)
    does = labels.names_by_person(ids, CastingLabel::DOES)
    good_for = labels.names_by_person(ids, CastingLabel::GOOD_FOR)
    people.map do |person|
      Row.new(person: person, does: does[person.id] || [], good_for: good_for[person.id] || [])
    end
  end
end
