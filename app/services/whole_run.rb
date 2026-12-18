# frozen_string_literal: true

# The same cast for the whole run (Tim and Andie, 2026-12-16: plays,
# musicals, dance concerts, tours). The production is cast once, role by
# role; a change reaches every coming date, and a cover steps in on one
# date without changing the others.
#
# Each date keeps its own cast, as every date does, so the casting board,
# replacements, calendars, and pay read a run like any other production.
# This brings the coming dates into line with the run's cast. A date with
# an order of its own (Show#use_custom_roles?), a finalized date, and a
# date in the past are left as they are.
class WholeRun
  Row = Struct.new(:role, :cast, :covers, :stepping, keyword_init: true)
  # A cover in for one date: who, on which date
  Stepping = Struct.new(:person, :show, keyword_init: true)

  attr_reader :production

  def initialize(production)
    @production = production
  end

  def roles = @roles ||= production.roles.where(show_id: nil).order(:position, :id).reject(&:break?)

  # The coming dates the run's cast reaches
  def dates
    @dates ||= production.shows.where(casting_enabled: true, canceled: [ false, nil ]).where("date_and_time >= ?", Time.current)
                         .order(:date_and_time).reject(&:use_custom_roles?)
  end

  def rows
    by_role = production.run_casts.includes(:person).order(:id).group_by(&:role_id)
    held = ShowPersonRoleAssignment.where(show_id: dates.map(&:id), role_id: roles.map(&:id), assignable_type: "Person").group_by(&:role_id)
    by_show = dates.index_by(&:id)
    roles.map do |role|
      mine = by_role[role.id].to_a
      covers = mine.select(&:cover).map(&:person)
      stepping = held[role.id].to_a.filter_map do |one|
        cover = covers.find { |person| person.id == one.assignable_id }
        Stepping.new(person: cover, show: by_show[one.show_id]) if cover
      end
      Row.new(role: role, cast: mine.reject(&:cover).map(&:person), covers: covers, stepping: stepping.sort_by { |one| one.show.date_and_time })
    end
  end

  # Who is cast in a role, and who covers it. Someone chosen as both is cast.
  def set!(role, cast_ids:, cover_ids:)
    cast_ids = people(cast_ids).first(role.total_slots)
    cover_ids = people(cover_ids) - cast_ids
    RunCast.transaction do
      production.run_casts.where(role: role).where.not(person_id: cast_ids + cover_ids).destroy_all
      cast_ids.each { |id| production.run_casts.find_or_initialize_by(role: role, person_id: id).update!(cover: false) }
      cover_ids.each { |id| production.run_casts.find_or_initialize_by(role: role, person_id: id).update!(cover: true) }
      dates.each { |show| align(show, role) }
    end
  end

  # A production that starts casting its whole run keeps what it has: a role
  # nobody is chosen for yet takes whoever holds it on every coming date.
  def adopt!
    return if dates.empty?

    taken = production.run_casts.pluck(:role_id).to_set
    held = ShowPersonRoleAssignment.where(show_id: dates.map(&:id), role_id: roles.map(&:id), assignable_type: "Person").group_by(&:role_id)
    roles.reject { |role| taken.include?(role.id) }.each do |role|
      everywhere = held[role.id].to_a.group_by(&:assignable_id).select { |_, mine| mine.map(&:show_id).uniq.size == dates.size }.keys
      people(everywhere).first(role.total_slots).each { |id| production.run_casts.create!(role: role, person_id: id) }
    end
  end

  # A cover takes one date from someone in the cast.
  def step_in!(role, show, cover:, out:)
    return false unless dates.include?(show) && production.run_casts.covers.exists?(role: role, person: cover)

    ShowPersonRoleAssignment.transaction do
      show.show_person_role_assignments.where(role: role, assignable_type: "Person", assignable_id: out.id).destroy_all
      show.show_person_role_assignments.find_or_create_by!(role: role, assignable: cover)
    end
    true
  end

  # The cover gives the date back to the cast.
  def step_out!(role, show, cover:)
    return false unless dates.include?(show)

    ShowPersonRoleAssignment.transaction do
      show.show_person_role_assignments.where(role: role, assignable_type: "Person", assignable_id: cover.id).destroy_all
      align(show, role)
    end
    true
  end

  # A date added to the run starts with the run's cast.
  def join(show)
    return unless show.casting_enabled? && !show.use_custom_roles?

    roles.each { |role| align(show, role) }
  end

  # Everyone the run's cast puts on a coming date, with those dates: what
  # Notify the cast sends.
  def assignments_by_person
    ShowPersonRoleAssignment.where(show_id: dates.map(&:id), role_id: roles.map(&:id), assignable_type: "Person")
                            .includes(:role, show: :production).group_by(&:assignable_id)
  end

  private

  def people(ids) = production.organization.people.where(id: Array(ids).map(&:to_i)).pluck(:id)

  # One date, one role: whoever is no longer cast leaves, a cover who is in
  # stays, and the cast fills what is open.
  def align(show, role)
    return if show.casting_finalized?

    mine = production.run_casts.where(role: role).to_a
    cast = mine.reject(&:cover).map(&:person_id)
    keep = cast + mine.select(&:cover).map(&:person_id)
    held = show.show_person_role_assignments.where(role: role, assignable_type: "Person")
    held.where.not(assignable_id: keep).destroy_all
    here = held.pluck(:assignable_id)
    (cast - here).each do |id|
      break if here.size >= role.total_slots

      show.show_person_role_assignments.create!(role: role, assignable_type: "Person", assignable_id: id)
      here << id
    end
  end
end
