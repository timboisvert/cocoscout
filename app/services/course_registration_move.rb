# frozen_string_literal: true

# A registered student moves to another run of the same course (the courses
# refresh, 2026-12-21): the registration goes with what the student paid, so
# both runs' money is worked out again. Attendance starts over, and the
# sessions the student was told about become the new run's.
#
# Only between runs paid the same way (the same contract, or none), since a
# contract's share is of its own run's registrations, and never out of a run
# whose payout is already paid.
class CourseRegistrationMove
  Result = Data.define(:ok, :error) do
    def ok? = ok
  end

  TAKING = %w[draft open closed].freeze
  GONE = %w[cancelled refunded declined expired].freeze

  # The runs a student of this run can move to, by when they start.
  def self.destinations(run)
    # A run paid in full; a run paid after each session can still be moved from.
    return [] if run.course_offering_payout&.paid? && !CoursePayoutCalculator.new(run).parts?

    CourseOffering.where(production_id: run.production_id, status: TAKING, contract_id: run.contract_id)
                  .where.not(id: run.id).reject(&:full?)
                  .sort_by { |other| other.sessions.first&.date_and_time || Time.zone.at(0) }
  end

  def self.call(registration, to:)
    from = registration.course_offering
    name = registration.person.name
    return Result.new(false, "Only a registered student can be moved.") unless registration.confirmed?
    return Result.new(false, "#{name} can't be moved to that run.") unless destinations(from).include?(to)
    if to.course_registrations.where(person_id: registration.person_id).where.not(status: GONE).exists?
      return Result.new(false, "#{name} is already in that run.")
    end

    registration.transaction do
      registration.update!(course_offering: to, attended_show_ids: [], told_sessions: CourseSessionChange.snapshot(to))
      [ from, to ].each { |run| CoursePayoutCalculator.new(run.reload).resync! }
    end
    CourseWaitlistJob.perform_later(from.id) if CourseWaitlistEntry.live.exists?(course_offering_id: from.id)
    Result.new(true, nil)
  rescue ActiveRecord::RecordNotUnique, ActiveRecord::RecordInvalid
    Result.new(false, "#{name} can't be moved to that run.")
  end
end
