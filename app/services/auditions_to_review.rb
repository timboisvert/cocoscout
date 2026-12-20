# frozen_string_literal: true

# The audition requests a user still has to vote on: requests in an open (or
# paused) audition that they haven't voted yes, no, or maybe on (Tim,
# 2026-11-20). An audition without voting, or where people book their own
# session, has nothing to vote on. A closed audition stops counting.
#
# Home's Actions line, the production page's To do line, and the Sign-ups
# page all read this, so they say the same number.
class AuditionsToReview
  Item = Data.define(:cycle, :production, :count)

  # auditions: the auditions to look at (by default, the active ones of these
  # productions).
  def self.for(user:, productions: nil, auditions: nil)
    new(user: user, productions: productions, auditions: auditions).items
  end

  def initialize(user:, productions: nil, auditions: nil)
    @user = user
    @auditions = auditions || AuditionCycle.where(production: productions)
  end

  def items
    @items ||= load_items
  end

  def total = items.sum(&:count)

  private

  def load_items
    return [] if @user.nil?

    cycles = @auditions.where(active: true, voting_enabled: true).where.not(auditions_by: "self_booked")
                       .includes(:production).to_a
                       .select { |c| %i[open paused].include?(c.timeline_status) }
    return [] if cycles.empty?

    voted = AuditionRequestVote.where(user: @user).select(:audition_request_id)
    counts = AuditionRequest.active.where(audition_cycle_id: cycles.map(&:id))
                            .where.not(id: voted).group(:audition_cycle_id).count

    cycles.filter_map { |c| (n = counts[c.id].to_i).positive? ? Item.new(cycle: c, production: c.production, count: n) : nil }
          .sort_by { |i| i.cycle.display_name.downcase }
  end
end
