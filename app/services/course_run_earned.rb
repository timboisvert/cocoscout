# frozen_string_literal: true

# What a run has earned so far, for a run paid after each session (Tim,
# 2026-12-24). Each registration's money is spread evenly across the
# sessions that were still to come when the student registered, and a
# session's share is earned once that session is over. So someone who
# registers after two of four sessions have met is earned across the last
# two, and a refunded registration is earned nothing: a refund takes from
# what is still to be paid.
#
# as_of is the moment to read it at: now, or the moment a payout part was
# closed (CourseOfferingPayout#earned_through_at).
class CourseRunEarned
  # The run's sessions that count: never a canceled one.
  def self.sessions(run)
    run.sessions.reject(&:canceled?)
  end

  attr_reader :run, :as_of

  def initialize(run, as_of: Time.current)
    @run = run
    @as_of = as_of
  end

  def sessions = @sessions ||= self.class.sessions(run).sort_by(&:date_and_time)

  # Sessions over by as_of.
  def passed = @passed ||= sessions.select { |session| over?(session, as_of) }
  def total = sessions.size
  def all_passed? = passed.size == total

  # How far through the run, for an amount that belongs to the whole run
  # (a flat amount for an instructor, the fee a contract keeps).
  def fraction = total.zero? ? 1r : Rational(passed.size, total)

  def revenue_cents = shares.sum { |share| share[:revenue] }
  def fee_cents = shares.sum { |share| share[:fee] }
  def net_cents = revenue_cents - fee_cents

  # The next session whose end adds to what is earned.
  def next_session = sessions.find { |session| !over?(session, as_of) }

  private

  def over?(session, moment) = session_end(session) <= moment

  def session_end(session) = session.ends_at || session.date_and_time

  def shares
    @shares ||= run.course_registrations.confirmed.map do |registration|
      part = earned_part(registration)
      { revenue: (registration.amount_cents.to_i * part).floor, fee: (registration.cocoscout_fee_cents.to_i * part).floor }
    end
  end

  # The share of a registration earned by as_of: of the sessions still to
  # come when they registered, how many are over. Someone who registered
  # after every session is earned at once.
  def earned_part(registration)
    at = registration.paid_at || registration.registered_at || registration.created_at
    theirs = sessions.reject { |session| over?(session, at) }
    return 1r if theirs.empty?

    Rational(theirs.count { |session| over?(session, as_of) }, theirs.size)
  end
end
