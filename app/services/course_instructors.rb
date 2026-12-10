# frozen_string_literal: true

# Who teaches a course, at three levels (Tim, 2026-12-10): the course's
# instructors (CourseInstructor), a run's own (own_instructors, in the
# course_offering_instructors rows a run always had), and one date's own
# (ShowInstructor), each an instructor or a guest instructor.
#
# Like the course's prices and spots (CourseSetup), the course's instructors
# are copied onto every run that has none of its own, so everything that
# reads a run's instructors keeps working: its public page, its payout, the
# team, and the Instructor role on its sessions.
class CourseInstructors
  LIVE_STATUSES = CourseSetup::LIVE_STATUSES

  # One instructor of a date, whichever level it came from.
  Entry = Data.define(:person, :kind, :pay_cents, :own) do
    def guest? = kind == "guest"
    def kind_words = ShowInstructor::KINDS.fetch(kind)
  end

  class << self
    def of(production)
      CourseInstructor.where(production_id: production.id).includes(:person).order(:position, :id).to_a
    end

    # The course's instructors become these people, in this order, and every
    # run still to come that uses the course's takes them.
    # rows: [{ person_id:, payout_type:, payout_percentage:, payout_cents: }]
    def set!(production, rows)
      CourseInstructor.transaction do
        ids = rows.map { |row| row[:person_id] }
        # Read fresh each time: the association may hold rows already removed.
        scope = CourseInstructor.where(production_id: production.id)
        scope.where.not(person_id: ids).destroy_all
        existing = scope.index_by(&:person_id)
        rows.each_with_index do |row, position|
          record = existing[row[:person_id]] || scope.new(person_id: row[:person_id])
          record.update!(position: position, **pay_attributes(row))
        end
        copy_to_runs!(production)
      end
    end

    def add!(production, person, **pay)
      rows = of(production).map { |row| row.slice(:person_id, :payout_type, :payout_percentage, :payout_cents).symbolize_keys }
      return if rows.any? { |row| row[:person_id] == person.id }

      set!(production, rows + [ { person_id: person.id, payout_type: "none", **pay } ])
    end

    def remove!(production, person_id)
      rows = of(production).reject { |row| row.person_id == person_id.to_i }
      set!(production, rows.map { |row| row.slice(:person_id, :payout_type, :payout_percentage, :payout_cents).symbolize_keys })
    end

    def copy_to_runs!(production)
      production.course_offerings.where(status: LIVE_STATUSES, own_instructors: false).find_each { |run| copy_to_run!(run) }
    end

    # The run's instructors become the course's. A person already on the run
    # keeps the bio and photo the run has for them.
    def copy_to_run!(offering)
      course = of(offering.production)
      ids = course.map(&:person_id)
      offering.course_offering_instructors.where.not(person_id: ids).destroy_all
      existing = CourseOfferingInstructor.where(course_offering_id: offering.id).index_by(&:person_id)
      course.each_with_index do |row, position|
        record = existing[row.person_id] || CourseOfferingInstructor.new(course_offering_id: offering.id, person_id: row.person_id)
        record.update!(position: position, payout_type: row.payout_type, payout_percentage: row.payout_percentage, payout_cents: row.payout_cents)
      end
      offering.update_columns(instructor_person_id: ids.first, instructor_name: course.map { |row| row.person.name }.join(", ").presence)
      changed!(offering)
    end

    # A run just set up with its instructors (the set-up steps). The first
    # run of a course gives the course its instructors. A later run uses the
    # course's when the same people were chosen in the same order, and keeps
    # its own when they differ.
    def adopt_run!(offering)
      production = offering.production
      run_rows = offering.course_offering_instructors.reload.to_a
      first_run = !production.course_offerings.where.not(id: offering.id).exists?

      if first_run && !CourseInstructor.exists?(production_id: production.id)
        run_rows.each_with_index do |row, position|
          CourseInstructor.create!(production_id: production.id, person_id: row.person_id, position: position, payout_type: row.payout_type,
                                                payout_percentage: row.payout_percentage, payout_cents: row.payout_cents)
        end
      elsif of(production).map(&:person_id) == run_rows.map(&:person_id)
        copy_to_run!(offering)
      else
        offering.update_columns(own_instructors: true)
      end
    end

    # Who teaches this date: its own instructors, or its run's.
    def for_session(show, run_rows: nil)
      own = show.show_instructors.sort_by { |row| [ row.position, row.id ] }
      return own.map { |row| Entry.new(person: row.person, kind: row.kind, pay_cents: row.pay_cents, own: true) } if own.any?

      rows = run_rows || show.course_offering&.course_offering_instructors.to_a
      rows.map { |row| Entry.new(person: row.person, kind: "instructor", pay_cents: nil, own: false) }
    end

    # "with Harlem Knight", "with guest instructor Dee Lovely", or nil when
    # the date has the run's instructors (said once for the whole run).
    def session_words(show)
      own = for_session(show).select(&:own)
      return nil if own.empty?

      parts = own.map { |entry| entry.guest? ? "guest instructor #{entry.person.name}" : entry.person.name }
      "with #{parts.to_sentence}"
    end

    # One date's own instructors, in place of its run's.
    def add_to_session!(show, person, kind:, pay_cents:)
      row = show.show_instructors.find_or_initialize_by(person_id: person.id)
      row.position = show.show_instructors.maximum(:position).to_i + 1 if row.new_record?
      row.update!(kind: kind, pay_cents: pay_cents)
      changed!(show.course_offering)
      row
    end

    def remove_from_session!(show, person_id)
      show.show_instructors.where(person_id: person_id).destroy_all
      changed!(show.course_offering)
    end

    # The date goes back to its run's instructors.
    def clear_session!(show)
      show.show_instructors.destroy_all
      changed!(show.course_offering)
    end

    # After any level changes: the Instructor role on the run's coming
    # sessions is held by exactly the people teaching each one, and a payout
    # already set up takes the new numbers.
    def changed!(offering)
      return unless offering

      sync_sessions!(offering)
      CoursePayoutCalculator.new(offering).resync!
    end

    def sync_sessions!(offering)
      production = offering.production
      role = production.roles.find_by(name: "Instructor")
      return unless role

      run_rows = offering.course_offering_instructors.reload.includes(:person).to_a
      teaching = []
      offering.sessions.where("date_and_time >= ?", Time.current).includes(show_instructors: :person).each do |show|
        people = for_session(show, run_rows: run_rows).map(&:person)
        teaching.concat(people)
        ShowPersonRoleAssignment.where(show: show, role: role, assignable_type: "Person").where.not(assignable_id: people.map(&:id)).destroy_all
        people.each { |person| ShowPersonRoleAssignment.find_or_create_by!(show: show, role: role, assignable: person) }
      end
      teaching.uniq.each { |person| welcome!(production, person) }
    end

    def pay_words(type, percentage, cents)
      case type
      when "percentage" then "#{percentage.to_f.round(2).to_s.sub(/\.0\z/, '')}% of what a run takes in, after fees"
      when "flat" then "#{ActiveSupport::NumberHelper.number_to_currency(cents.to_i / 100.0)} per run"
      else "No payout"
      end
    end

    # A payout type and the one number entered for it, as columns.
    def pay_from_form(type, value)
      type = type.to_s.presence_in(CourseOfferingInstructor::PAYOUT_TYPES) || "none"
      { payout_type: type,
        payout_percentage: (value.presence if type == "percentage"),
        payout_cents: ((value.to_f * 100).round if type == "flat") }
    end

    private

    def pay_attributes(row)
      type = row[:payout_type].to_s.presence_in(CourseOfferingInstructor::PAYOUT_TYPES) || "none"
      { payout_type: type,
        payout_percentage: (row[:payout_percentage] if type == "percentage"),
        payout_cents: (row[:payout_cents] if type == "flat") }
    end

    # Someone teaching here is one of the organization's people and in the
    # course's talent pool, so the sessions show on their own schedule.
    def welcome!(production, person)
      organization = production.organization
      organization.people << person unless organization.people.exists?(id: person.id)
      pool = production.talent_pool
      pool.talent_pool_memberships.create!(member: person) unless pool.talent_pool_memberships.exists?(member: person)
    end
  end
end
