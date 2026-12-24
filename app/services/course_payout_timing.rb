# frozen_string_literal: true

# When a run is paid out (Tim, 2026-12-24): when it is over, or after each
# session. The course chooses (CourseSetup#payout_timing) and a run can
# differ (CourseOffering#payout_timing, nil for the course's). After each
# session only means something on a run with more than one session.
#
# A run paid after each session is paid in parts (CourseOfferingPayout, one
# per part): each part is what the run has earned so far (CourseRunEarned),
# less what earlier parts already covered. A refund takes from what is
# still to be paid, and someone who registers after sessions have met is
# earned across the sessions they have left.
module CoursePayoutTiming
  # After each session is what a course starts with (Tim, 2026-12-24:
  # "Default should be to pay it after each session").
  WAYS = { "each_session" => "After each session", "run_end" => "When the run is over" }.freeze
  DEFAULT = "each_session"

  module_function

  # What the run is set to, whether or not it has the sessions for it.
  def chosen(run)
    own = run.payout_timing.presence
    return own if WAYS.key?(own)

    course = CourseSetup.find_by(production_id: run.production_id)&.payout_timing
    WAYS.key?(course) ? course : DEFAULT
  end

  def own?(run) = WAYS.key?(run.payout_timing.to_s)

  # The run is paid in parts, as its sessions pass.
  def each_session?(run)
    chosen(run) == "each_session" && CourseRunEarned.sessions(run).size > 1
  end

  def words(run) = WAYS.fetch(chosen(run))

  # The setting changed: each run's unpaid payout is worked out again, the
  # new way. A payout something has moved in stays as it is.
  def changed!(runs)
    runs.each do |run|
      payout = run.course_offering_payout
      next if payout.nil? || payout.paid? || payout.closed?

      payout.update_columns(earned_through_at: nil)
      CoursePayoutCalculator.new(run.reload).calculate!
    end
  end

  # Something is ready to be paid: for a run paid when it is over, nothing
  # until its last session has passed; for one paid after each session,
  # once it has earned more than its paid payouts covered.
  def ready?(run)
    return unpaid_cents(run).positive? if each_session?(run)

    !run.upcoming_sessions.exists?
  end

  # What the run has earned, after fees, that no paid payout has covered.
  def unpaid_cents(run)
    earned = CourseRunEarned.new(run)
    earned.net_cents - run.course_offering_payouts.select(&:paid?).sum { |part| part.net_revenue_cents.to_i }
  end
end
