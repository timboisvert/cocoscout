# frozen_string_literal: true

# A run's Money, as its page shows it (the courses refresh, Tim 2026-12-21:
# "The money is related to the course and the run, not the session"): what
# came in, who is paid, and how it is paid. One reading of the run's
# payout (CoursePayoutCalculator, CoursePayoutSettlement) for the run's
# page and the course's table of its runs.
class CourseRunMoney
  Row = Data.define(:payee, :name, :rule, :amount_cents, :state, :line, :organization, :instructor) do
    def organization? = organization
    def paid? = state == :paid
  end

  STATES = {
    paid: [ "Paid", "bg-green-100 text-green-800" ],
    in_run: [ "In the payout run", "bg-pink-100 text-pink-700" ],
    needs_bank: [ "Needs a bank account", "bg-amber-100 text-amber-800" ],
    ready: [ "Ready to pay", "bg-gray-100 text-gray-700" ],
    by_hand: [ "You pay them", "bg-gray-100 text-gray-700" ],
    kept: [ "Stays in your CocoScout balance", "bg-gray-100 text-gray-700" ]
  }.freeze

  attr_reader :run, :organization, :payout

  def initialize(run)
    @run = run
    @organization = run.production.organization
    @payout = run.course_offering_payout
    # A run that has taken money has a payout, so there is always something to read.
    @payout ||= CoursePayoutCalculator.new(run).calculate! if run.course_registrations.confirmed.exists?
    # A run paid after each session: a session ending adds to what is ready,
    # and the next part opens once the last one is paid.
    @payout = CoursePayoutCalculator.new(run).advance! if @payout
    CoursePayoutCalculator.new(run).refresh_summary! if @payout
    @payout&.reload
  end

  # A run paid out when it is over that still has a session to come:
  # nothing is sent yet (Tim, 2026-12-24: "It shouldn't be doing the payout
  # until it's completed").
  def waiting_for_the_end? = !parts? && !payout&.closed? && run.upcoming_sessions.exists?
  def last_session = CourseRunEarned.sessions(run).max_by(&:date_and_time)

  # Paid after each session, in parts (CoursePayoutTiming).
  def parts? = @parts ||= CoursePayoutCalculator.new(run).parts? && !(payout && payout.earned_through_at.nil? && payout.closed?)
  def earned = @earned ||= CourseRunEarned.new(run, as_of: payout&.earned_through_at || Time.current)
  def earlier_parts = payout ? payout.earlier_parts.sort_by(&:part_number) : []
  # What the run has earned after fees by the sessions this payout reaches,
  # and how much of it earlier payouts already covered.
  def earned_net_cents = earned.net_cents
  def covered_cents = earlier_parts.sum { |part| part.net_revenue_cents.to_i }
  def part_cents = payout&.net_revenue_cents.to_i
  # Sessions that have ended since this payout was closed: their share
  # joins the next payout.
  def sessions_since = CourseRunEarned.new(run).passed.size - earned.passed.size

  def any? = payout.present?

  def registered = @registered ||= run.course_registrations.confirmed.count
  def refunded = @refunded ||= run.course_registrations.refunded.count
  def refunds_cents = @refunds_cents ||= run.course_registrations.refunded.sum(:amount_cents)
  # The whole run's money, however many payouts it is paid in.
  def taken_cents
    return 0 unless payout

    parts? ? run.course_registrations.confirmed.sum(:amount_cents) : payout.effective_revenue_cents
  end
  def gross_cents = taken_cents + refunds_cents
  def fees_cents = parts? ? (payout ? run.course_registrations.confirmed.sum(:cocoscout_fee_cents) : 0) : payout&.platform_fee_cents.to_i
  def net_cents = parts? ? taken_cents - fees_cents : payout&.net_revenue_cents.to_i
  def tax_cents = @tax_cents ||= run.course_registrations.confirmed.sum(:tax_cents)
  def adjusted? = payout&.total_revenue_override_cents.present?

  def contract
    held = run.contract
    held if held&.revenue_share? || held&.ticket_revenue_minus_fee?
  end

  def settlement = @settlement ||= (CoursePayoutSettlement.new(payout) if payout)

  def pooled? = CocoScoutBalance.pooled?(organization)
  def producer? = CourseInstructorPay.chosen?(organization)
  def by_the_organization? = CourseInstructorPay.by_the_organization?(organization)
  def fee_cents = settlement ? settlement.fee_cents : 0
  def fee_people = settlement ? settlement.fee_people : []
  def others_cents = people.sum { |row| row.amount_cents.to_i }
  def organization_cents = settlement ? settlement.org_receives_cents : 0

  # Everyone but the organization: the people CocoScout pays, the people the
  # organization pays itself, and the instructors who are paid nothing.
  def people
    @people ||= begin
      return [] unless settlement

      paid_rows = settlement.rows.reject { |row| row[:is_org] }.map { |row| person_row(row, state_of(row[:source], row[:payee])) }
      own_rows = settlement.by_hand_rows.map { |row| person_row(row, row[:paid] ? :paid : :by_hand) }
      listed = (paid_rows + own_rows).filter_map { |row| row.payee if row.instructor }
      # On a contract the contract names who is paid; an instructor it pays nothing is not a row.
      unpaid = (contract ? [] : run.course_offering_instructors.includes(:person)).reject { |coi| listed.include?(coi.person) }.map do |coi|
        Row.new(payee: coi.person, name: coi.person.name, rule: rule_for(coi), amount_cents: nil, state: nil, line: nil, organization: false, instructor: true)
      end
      paid_rows + own_rows + unpaid
    end
  end

  # The organization's own row, last.
  def organization_row
    return nil unless settlement

    @organization_row ||= begin
      source = settlement.rows.find { |row| row[:is_org] }
      state = if payout.paid? || (source && state_of(payout, organization) == :paid) then :paid
      elsif pooled? then :kept
      elsif source then state_of(payout, organization)
      end
      rule = fee_cents.positive? ? "After #{money(fee_cents)} for paying #{fee_people.map(&:name).to_sentence}" : "What the run keeps after everyone else"
      Row.new(payee: organization, name: organization.name, rule: rule, amount_cents: organization_cents, state: state, line: nil, organization: true, instructor: false)
    end
  end

  def rows = people + [ organization_row ].compact

  # The rows a payout run can take now, and the ones already in it.
  def ready = payable.select { |row| row.state == :ready }
  def in_run = payable.select { |row| row.state == :in_run }
  def waiting_on_bank = payable.select { |row| row.state == :needs_bank }
  def settled? = payout&.paid? || (payable.any? && payable.all?(&:paid?) && people.none? { |row| row.state == :by_hand })

  def state_words(state) = STATES.fetch(state).first
  def state_tone(state) = STATES.fetch(state).last

  private

  # Rows that ride a payout run: never one the organization pays itself, and
  # never the organization's own while its share stays in its balance.
  def payable
    rows.select { |row| row.amount_cents.to_i.positive? && %i[ready in_run needs_bank paid].include?(row.state) }
  end

  def person_row(row, state)
    line = row[:source]
    details = line.calculation_details || {}
    coi = run.course_offering_instructors.detect { |one| one.person_id == line.payee_id } if details["type"] == "instructor" && line.payee_type == "Person"
    rule = if coi && coi.payout_type != "none" then rule_for(coi)
    elsif details["type"] == "instructor" then "Amount entered by hand"
    else row[:kind]
    end
    Row.new(payee: row[:payee], name: row[:name], rule: rule, amount_cents: row[:amount_cents], state: state, line: line, organization: false,
            instructor: details["type"] == "instructor")
  end

  def rule_for(coi)
    words = CourseInstructors.pay_words(coi.payout_type, coi.payout_percentage, coi.payout_cents)
    words = words.sub("of what a run takes in", "of what this run takes in").sub("per run", "for this run")
    run.own_instructors? ? "#{words} · this run only" : words
  end

  # Where a payee stands: paid, waiting in the run, ready, or with no bank.
  def state_of(source, payee)
    return :paid if source.respond_to?(:paid?) && source.paid? && source.is_a?(CourseOfferingPayoutLineItem)

    contribution = PayoutContribution.find_by(source: source)
    return (contribution.payout_batch_item&.paid? ? :paid : :in_run) if contribution
    return :needs_bank unless payee.respond_to?(:can_receive_payouts?) && payee.can_receive_payouts?

    :ready
  end

  def money(cents) = ActiveSupport::NumberHelper.number_to_currency(cents / 100.0)
end
