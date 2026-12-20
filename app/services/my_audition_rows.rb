# frozen_string_literal: true

# The rows of a performer's My Auditions (Tim's drawing P-my-auditions-phone):
# each audition sitting they were invited to or booked, and each audition
# request on its own, with where it stands. What was decided
# (AuditionDecision) shows only once Notify has told them.
#
#   MyAuditionRows.new(person_ids).rows                 # coming up and recent
#   MyAuditionRows.new(person_ids, earlier: true).rows  # before that
class MyAuditionRows
  RECENT = 30.days
  DECIDED_RECENT = 60.days

  Row = Struct.new(:key, :kind, :time, :cycle, :person, :audition, :request, :decision, :status, :tone, :line, :upcoming,
                   keyword_init: true) do
    def waiting_on_them? = kind == :audition && upcoming && !cycle.auditions_by_self_booked? && audition.pending_response?
  end

  TONES = {
    amber: "bg-amber-100 text-amber-800",
    green: "bg-green-100 text-green-800",
    gray: "bg-gray-100 text-gray-700"
  }.freeze

  def self.row_for_audition(audition)
    new([ audition.auditionable_id ]).send(:audition_row, audition, decisions_for([ audition.audition_session.audition_cycle_id ], [ audition.auditionable_id ]))
  end

  # { [cycle_id, person_id] => notified AuditionDecision }
  def self.decisions_for(cycle_ids, person_ids)
    AuditionDecision.where(audition_cycle_id: cycle_ids, person_id: person_ids).where.not(notified_at: nil)
                    .includes(audition_decision_casts: %i[show role])
                    .index_by { |d| [ d.audition_cycle_id, d.person_id ] }
  end

  def initialize(person_ids, earlier: false)
    @person_ids = person_ids
    @earlier = earlier
  end

  def rows
    return [] if @person_ids.empty?

    auditions = invited_auditions
    requests = AuditionRequest.active.where(requestable_type: "Person", requestable_id: @person_ids)
                              .includes(audition_cycle: %i[production organization]).to_a
    decisions = self.class.decisions_for((auditions.map { |a| a.audition_session.audition_cycle_id } + requests.map(&:audition_cycle_id)).uniq, @person_ids)

    sat = auditions.map { |a| [ a.audition_session.audition_cycle_id, a.auditionable_id ] }.to_set
    audition_rows = auditions.map { |a| audition_row(a, decisions) }
    request_rows = requests.reject { |r| sat.include?([ r.audition_cycle_id, r.requestable_id ]) }
                           .map { |r| request_row(r, decisions) }

    chosen = (audition_rows + request_rows).select { |row| recent?(row) != @earlier }
    upcoming, others = chosen.partition(&:upcoming)
    upcoming.sort_by(&:time) + others.sort_by(&:time).reverse
  end

  private

  # Sittings they've been told of: invited (Notify set invited_at; before it,
  # the audition's invitations were made final) or booked themselves.
  def invited_auditions
    scope = Audition.includes(audition_session: [ :location, { audition_cycle: %i[production organization] } ], audition_request: [])
                    .joins(audition_session: :audition_cycle)
                    .where(auditionable_type: "Person", auditionable_id: @person_ids)
    # invited_at alone says it: Notify sets it, booking a time yourself sets
    # it, and the sittings from before it were marked when it was added. A
    # place a manager just put someone in shows only after Notify.
    told = "auditions.invited_at IS NOT NULL"
    scope.where(told).to_a
  end

  def recent?(row)
    return row.time >= RECENT.ago if row.kind == :audition
    return row.decision.notified_at >= DECIDED_RECENT.ago if row.decision

    cycle = row.cycle
    cycle.active && (cycle.closes_at.nil? || cycle.closes_at >= RECENT.ago)
  end

  def audition_row(audition, decisions)
    session = audition.audition_session
    cycle = session.audition_cycle
    decision = decisions[[ cycle.id, audition.auditionable_id ]]
    upcoming = session.start_at >= Time.current
    status, tone =
      if decision then [ "Decided", :gray ]
      elsif !upcoming then [ "Past", :gray ]
      elsif cycle.auditions_by_self_booked? then [ "Booked", :green ]
      elsif audition.accepted? then [ "Confirmed", :green ]
      elsif audition.declined? then [ "Can't make it", :gray ]
      else [ "Waiting on you", :amber ]
      end
    line = [ session.start_at.strftime("%-I:%M %p"), session.location&.name ].compact.join(" · ")
    Row.new(key: "audition-#{audition.id}", kind: :audition, time: session.start_at, cycle: cycle,
            person: audition.auditionable, audition: audition, request: audition.audition_request, decision: decision,
            status: status, tone: tone, line: line, upcoming: upcoming)
  end

  def request_row(request, decisions)
    cycle = request.audition_cycle
    decision = decisions[[ cycle.id, request.requestable_id ]]
    video = cycle.auditions_by_video? || request.auditioning_by_video?
    Row.new(key: "request-#{request.id}", kind: :request, time: request.created_at, cycle: cycle,
            person: request.requestable, audition: nil, request: request, decision: decision,
            status: decision ? "Decided" : "Received", tone: :gray,
            line: video ? "Video audition request" : "Audition request", upcoming: false)
  end
end
