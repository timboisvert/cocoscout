# frozen_string_literal: true

# A pool's people as its page lists them: what each does and is good for, the
# last date they were on here, and how many dates they've been on this year.
# Dates count across the organization, whichever production they were in.
class TalentPoolRoster
  Row = Struct.new(:person, :does, :good_for, :last_on, :this_year, keyword_init: true) do
    def never_on? = last_on.nil?
    def lately? = last_on.present? && last_on >= 6.months.ago
  end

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
    been_on = ShowPersonRoleAssignment.joins(show: :production)
                                      .where(assignable_type: "Person", assignable_id: ids, productions: { organization_id: @organization.id })
                                      .where(shows: { canceled: false, date_and_time: ..Time.current })
    last_on = been_on.group(:assignable_id).maximum("shows.date_and_time")
    this_year = been_on.where(shows: { date_and_time: Time.current.beginning_of_year.. }).group(:assignable_id).distinct.count(:show_id)
    people.map do |person|
      Row.new(person: person, does: does[person.id] || [], good_for: good_for[person.id] || [], last_on: last_on[person.id], this_year: this_year[person.id].to_i)
    end
  end
end
