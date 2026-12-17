# frozen_string_literal: true

# How often an organization has cast people, read while casting: when each was
# last cast, how many of its dates this year, and how often they couldn't make
# one. A date still to come isn't history yet, and a canceled one never was.
class CastingHistory
  Past = Struct.new(:last_on, :times, :couldnt, keyword_init: true)

  def initialize(organization, person_ids, misses: false)
    @organization = organization
    @person_ids = person_ids
    @misses = misses
  end

  def for(person) = (@all ||= load).fetch(person.id) { Past.new(times: 0, couldnt: 0) }

  # How many dates they've held a role or act of this name on, ever.
  def self.times_as(organization, person, name)
    assignments(organization, [ person.id ]).joins(:role).where("lower(trim(roles.name)) = ?", name.to_s.strip.downcase).distinct.count(:show_id)
  end

  Detail = Struct.new(:dates, :ever, :coming, :coming_dates, :acts, :roles, :misses, keyword_init: true)
  # One date on the line: when, the production, and what they were cast as
  On = Struct.new(:at, :production, :as, keyword_init: true)

  # Everything about one person, for their card: each date in the past year
  # and each one to come, how many ever, the acts and the roles they're cast
  # as most, and each time they needed a replacement in the past year (nil
  # for someone who isn't shown those).
  def self.detail(organization, person, misses: false)
    past = assignments(organization, [ person.id ])
    since = 1.year.ago
    ahead = ShowPersonRoleAssignment.joins(show: :production).where(assignable_type: "Person", assignable_id: person.id, productions: { organization_id: organization.id },
                                                                    shows: { canceled: false, date_and_time: Time.current.. })
    missed = if misses
      RoleVacancy.joins(show: :production).includes(:role, :filled_by, show: :production)
                 .where(vacated_by_type: "Person", vacated_by_id: person.id, productions: { organization_id: organization.id }, role_vacancies: { created_at: since.. })
                 .where.not(status: :cancelled).order("shows.date_and_time DESC").to_a.uniq(&:show_id)
    end
    dated = lambda do |cast|
      cast.includes(:role, show: :production).group_by(&:show).map { |show, theirs| On.new(at: show.date_and_time, production: show.production.name, as: theirs.filter_map { |one| one.role&.name }.uniq) }.sort_by(&:at)
    end
    # An act is a spot in a running order; anything else is a role.
    act = "(COALESCE(NULLIF(shows.casting_mode, ''), productions.casting_mode) = 'act_based' AND roles.standing = FALSE)"
    most = ->(which) { past.joins(:role).where(Arel.sql("#{act} = #{which}")).group("roles.name").order(Arel.sql("COUNT(DISTINCT show_person_role_assignments.show_id) DESC")).limit(5).distinct.count(:show_id).to_a }
    coming = dated.call(ahead)
    Detail.new(dates: dated.call(past.where(shows: { date_and_time: since.. })), ever: past.distinct.count(:show_id), coming: coming.size, coming_dates: coming,
               acts: most.call("TRUE"), roles: most.call("FALSE"), misses: missed)
  end

  def self.assignments(organization, person_ids)
    ShowPersonRoleAssignment.joins(show: :production)
                            .where(assignable_type: "Person", assignable_id: person_ids, productions: { organization_id: organization.id },
                                   shows: { canceled: false, date_and_time: ...Time.current })
  end

  private

  def load
    year = Time.current.beginning_of_year
    cast = self.class.assignments(@organization, @person_ids)
    last_on = cast.group(:assignable_id).maximum("shows.date_and_time")
    times = cast.where(shows: { date_and_time: year... }).group(:assignable_id).distinct.count(:show_id)
    # One they took back was one they made.
    couldnt = @misses ? RoleVacancy.joins(show: :production).where(vacated_by_type: "Person", vacated_by_id: @person_ids, productions: { organization_id: @organization.id })
                                   .where.not(status: :cancelled).where(role_vacancies: { created_at: year... })
                                   .group(:vacated_by_id).distinct.count(:show_id) : {}
    @person_ids.index_with { |id| Past.new(last_on: last_on[id]&.in_time_zone, times: times[id].to_i, couldnt: couldnt[id].to_i) }
  end
end
