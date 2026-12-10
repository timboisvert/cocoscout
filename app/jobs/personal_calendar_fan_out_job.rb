# frozen_string_literal: true

# Something changed that people's own calendars carry (KeptOnPersonalCalendars):
# work out whose Google calendars it touches and ask for each to be brought
# up to date. Only people who connected Google are ever looked at, so the
# lookups stay small however large the production is.
class PersonalCalendarFanOutJob < ApplicationJob
  queue_as :background

  def perform(whose)
    whose = whose.to_h.symbolize_keys
    @connected = PersonalCalendar.on_google.pluck(:user_id)
    return if @connected.empty?

    person_ids = Array(whose[:person_ids])
    person_ids += GroupMembership.where(group_id: whose[:group_ids]).pluck(:person_id) if whose[:group_ids].present?
    person_ids += production_people(whose[:production_id]) if whose[:production_id]
    person_ids += audition_people(AuditionSession.where(id: whose[:audition_session_id])) if whose[:audition_session_id]
    person_ids += audition_people(AuditionSession.where(audition_cycle_id: whose[:audition_cycle_id])) if whose[:audition_cycle_id]
    person_ids += ShiftAssignment.where(shift_id: whose[:shift_id]).pluck(:person_id) if whose[:shift_id]
    person_ids += week_people(whose[:organization_id], whose[:week_start]) if whose[:organization_id] && whose[:week_start]

    PersonalCalendar.request_sync_for_people(person_ids)
  end

  private

  # The connected people's profiles, and the groups each is in.
  def profiles = @profiles ||= Person.where(user_id: @connected).pluck(:id)
  def memberships = @memberships ||= GroupMembership.where(person_id: profiles).pluck(:group_id, :person_id)

  # Everyone connected who has anything to do with a production: in its
  # talent pool (their own or a shared one), cast in it themselves or with a
  # group, signed up for one of its dates, or taking or teaching its course.
  def production_people(production_id)
    return [] if profiles.empty?

    production = Production.where(id: production_id)
    shows = Show.where(production_id: production_id)
    cast = ShowPersonRoleAssignment.where(show_id: shows.select(:id))
    group_ids = cast.where(assignable_type: "Group", assignable_id: memberships.map(&:first)).distinct.pluck(:assignable_id)

    production.joins(talent_pools: :people).where(people: { id: profiles }).pluck("people.id") +
      production.joins(talent_pool_shares: { talent_pool: :people }).where(people: { id: profiles }).pluck("people.id") +
      cast.where(assignable_type: "Person", assignable_id: profiles).distinct.pluck(:assignable_id) +
      memberships.select { |group_id, _| group_ids.include?(group_id) }.map(&:last) +
      shows.joins(sign_up_form_instances: { sign_up_slots: :sign_up_registrations })
           .where(sign_up_registrations: { person_id: profiles }).distinct.pluck("sign_up_registrations.person_id") +
      CourseRegistration.joins(:course_offering).where(course_offerings: { production_id: production_id }, person_id: profiles).pluck(:person_id) +
      CourseOfferingInstructor.joins(:course_offering).where(course_offerings: { production_id: production_id }, person_id: profiles).pluck(:person_id)
  end

  def audition_people(sessions)
    auditions = Audition.where(audition_session_id: sessions.select(:id))
    auditions.where(auditionable_type: "Person").pluck(:auditionable_id) +
      GroupMembership.where(group_id: auditions.where(auditionable_type: "Group").select(:auditionable_id)).pluck(:person_id)
  end

  # Everyone on an organization's schedule the week it was made final, or
  # taken back to a draft.
  def week_people(organization_id, week_start)
    week = Date.parse(week_start.to_s)
    ShiftAssignment.joins(:shift)
                   .where(shifts: { organization_id: organization_id, starts_at: week.beginning_of_day..(week + 6.days).end_of_day })
                   .pluck(:person_id)
  end
end
