# frozen_string_literal: true

# The people in one audition, as its People section lists them (1.5.3, Tim
# 2026-12-19): one row per audition request, with what they do, the team's
# votes, and the stage they are at.
#
#   new         nothing has happened yet
#   invited     put in a session (or, for They choose a session, booked one)
#   auditioned  their session is over and they did not say they couldn't come
#   decided     a decision is saved
#
# Without in person (their request is enough, by video) there are only New
# and Decided.
class AuditionPeople
  STAGES = %w[new invited auditioned decided].freeze

  Row = Data.define(:request, :person, :does, :yes, :maybe, :no, :stage, :decision, :audition) do
    def votes? = (yes + maybe + no).positive?
  end

  attr_reader :audition

  def initialize(audition, removed: false)
    @audition = audition
    @removed = removed
  end

  def rows
    @rows ||= build_rows
  end

  def stages
    audition.in_person_possible? ? STAGES : %w[new decided]
  end

  def count(stage) = rows.count { |row| row.stage == stage }

  def row_for(person_id) = rows.find { |row| row.person.id == person_id.to_i }

  # What they do, across everyone here, for the filter.
  def does_choices = rows.flat_map(&:does).uniq.sort_by(&:downcase)

  def self.stage_words(audition, stage)
    case stage
    when "new" then "New"
    when "invited" then audition.auditions_by_self_booked? ? "Booked" : "Invited"
    when "auditioned" then "Auditioned"
    when "decided" then "Decided"
    end
  end

  private

  def build_rows
    requests = audition.audition_requests.where(requestable_type: "Person")
    requests = @removed ? requests.archived : requests.active
    requests = requests.includes(requestable: { profile_headshots: { image_attachment: :blob } }).order(:created_at).to_a
    people = requests.map(&:requestable).compact
    ids = people.map(&:id)

    does = CastingLabels.new(audition.organization).names_by_person(ids, CastingLabel::DOES)
    votes = AuditionRequestVote.where(audition_request_id: requests.map(&:id)).group(:audition_request_id, :vote).count
    decisions = audition.audition_decisions.where(person_id: ids).includes(:audition_decision_pools, :audition_decision_casts).index_by(&:person_id)
    sittings = Audition.joins(:audition_session).where(audition_request_id: requests.map(&:id))
                       .includes(:audition_session).order("audition_sessions.start_at").group_by(&:audition_request_id)

    requests.filter_map do |request|
      person = request.requestable
      next unless person

      sitting = sittings[request.id]&.last
      decision = decisions[person.id]
      Row.new(request: request, person: person, does: does[person.id] || [],
              yes: votes[[ request.id, "yes" ]].to_i, maybe: votes[[ request.id, "maybe" ]].to_i, no: votes[[ request.id, "no" ]].to_i,
              stage: stage_of(decision, sitting), decision: decision, audition: sitting)
    end
  end

  def stage_of(decision, sitting)
    return "decided" if decision
    return "new" unless sitting
    return "auditioned" if sitting.audition_session.end_at&.past? && !sitting.declined?

    "invited"
  end
end
