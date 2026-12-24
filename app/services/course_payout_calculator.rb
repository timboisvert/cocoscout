# frozen_string_literal: true

# Calculates what the organization owes a contractor for a course offering.
#
# Revenue flow:
#   A student pays by card, priced like a ticket (CoursePricing): our 50 cents
#   and card processing are paid on top by the student, or come out of the
#   organization's share when it absorbs them. Each registration stores what
#   the organization gave up (cocoscout_fee_cents); registrations from before
#   December 2026 store the 10% they were charged then.
#
# This calculator computes what the org owes the contractor from
# their share of the net revenue (after applicable fees).
#
# No contract = no payout needed (org already has all the money).
#
# A run paid after each session (CoursePayoutTiming; Tim, 2026-12-24) is
# paid in parts. Each part is a payout of its own, worked out the same way
# from what the run has earned so far (CourseRunEarned), less what the
# parts before it already covered. Only one part is unpaid at a time: it
# grows as sessions pass until something of it moves (a line paid, or it
# joins a payout run), and the next part opens once it is paid.
class CoursePayoutCalculator
  attr_reader :course_offering

  def initialize(course_offering)
    @course_offering = course_offering
  end

  # Keep the revenue summary (revenue / fee / net) current with registrations,
  # without regenerating line items — safe to run on every payout-page view so a
  # stale calculation doesn't linger. No-op if there's no payout or it's paid.
  def refresh_summary!
    payout = current
    return if payout.nil? || payout.paid?

    payout.update!(summary_attributes(compute(payout)))
    payout
  end

  # Paid in parts, as sessions pass. A run that was, and has a paid part,
  # stays so whatever its setting says now.
  def parts?
    CoursePayoutTiming.each_session?(course_offering) ||
      course_offering.course_offering_payouts.any? { |part| part.paid? && part.earned_through_at.present? }
  end

  # Time moves a run paid in parts: a session ending adds to what it has
  # earned. Brings the unpaid part up to now, or opens the next part once
  # the last one is paid and there is more to pay. Nothing happens to a part
  # something has moved in, or to a run paid when it is over.
  def advance!
    payout = current
    return payout unless parts? && payout

    if payout.paid?
      upcoming = course_offering.course_offering_payouts.build(part_number: payout.part_number + 1)
      fresh = compute(upcoming)
      course_offering.course_offering_payouts.reset
      return payout unless fresh[:total_revenue_cents].positive? || fresh[:line_items].any?

      return calculate!
    end
    return payout if payout.closed?

    reach = payout.earned_through_at
    resync! if reach.nil? || CourseRunEarned.new(course_offering, as_of: reach).passed.size != CourseRunEarned.new(course_offering).passed.size
    current
  end

  # Bring the payout back in line with its registrations after one of them
  # changes — a refund, a cancellation, a confirmation. The revenue summary is
  # recomputed and every line item that hangs off it is re-derived:
  #
  #   * Nothing kept (every registration refunded, or none confirmed yet):
  #     nobody is owed anything out of money we don't have. Every unpaid line
  #     item goes, contract or instructor, auto or hand-entered.
  #   * Money still kept: items the calculator derived from the split (a
  #     percentage instructor, a contract share) are re-amounted from the new
  #     net; amounts a person typed in stay as they set them.
  #
  # A line item already sitting on an OPEN payout run is pulled off it first so
  # the run re-totals (PayoutContribution#resettle_item_and_batch); one on a
  # PAID run is history and is left alone, as is a payout that's been paid.
  def resync!
    payout = current
    return if payout.nil? || payout.paid?

    result = compute(payout)
    in_parts = result.key?(:earned_through_at)

    CourseOfferingPayout.transaction do
      payout.update!(summary_attributes(result))

      if result[:total_revenue_cents].zero? && !in_parts
        payout.line_items.each { |li| drop_line_item(li) }
      else
        payout.line_items.each { |li| rederive_line_item(li, result) }
        # A date given its own paid instructor after the payout was set up.
        # A part gains every line a session passing has earned.
        result[:line_items].each do |attrs|
          next unless in_parts || attrs.dig(:calculation_details, :type) == "session_instructor"
          next if payout.line_items.any? { |li| same_line?(attrs, li) }

          payout.line_items.create!(attrs)
        end
      end

      # The org's own remainder rides the run as a contribution sourced from the
      # payout itself; with the numbers changed it has to be re-added fresh.
      release_from_open_run(payout)

      payout.update!(total_payout_cents: payout.line_items.reload.sum(:amount_cents))
    end

    payout
  end

  # What one instructor is paid from this run just changed (the run's Money,
  # "Change what they're paid for this run"): their own line is worked out
  # again from the rule, whether it came from a rule before or was an amount
  # entered by hand. A line already paid is left as it is.
  def instructor_rule_changed!(person)
    payout = current
    return if payout.nil? || payout.paid?

    result = compute(payout)
    fresh = result[:line_items].find { |attrs| attrs.dig(:calculation_details, :type) == "instructor" && attrs[:payee_id] == person.id }
    lines = payout.line_items.select { |li| li.payee_type == "Person" && li.payee_id == person.id && (li.calculation_details || {})["type"] == "instructor" }

    CourseOfferingPayout.transaction do
      settled = lines.reject { |li| revisable?(li) }
      (lines - settled).each { |li| drop_line_item(li) }
      payout.line_items.create!(fresh) if fresh && settled.empty?
      release_from_open_run(payout)
      payout.update!(summary_attributes(result).merge(total_payout_cents: payout.line_items.reload.sum(:amount_cents), status: "calculated"))
    end
    payout
  end

  def calculate!
    payout = current
    # The next part, once the last one is paid.
    payout = course_offering.course_offering_payouts.build(part_number: payout.part_number + 1) if payout&.paid? && parts?
    payout ||= course_offering.course_offering_payouts.build

    result = compute(payout)

    payout.assign_attributes(
      summary_attributes(result).merge(
        total_payout_cents: result[:total_payout_cents],
        status: "calculated",
        calculated_at: Time.current
      )
    )

    CourseOfferingPayout.transaction do
      payout.save!
      # Regenerate from the deal. When the deal now produces nothing (revenue
      # gone, or no split configured), the old rows still go — a payout with
      # nothing to pay must not keep line items saying otherwise.
      payout.line_items.each { |li| drop_line_item(li) }
      result[:line_items].each do |li_attrs|
        payout.line_items.create!(li_attrs)
      end
    end
    course_offering.association(:course_offering_payout).reset
    course_offering.course_offering_payouts.reset

    payout
  end

  def preview
    compute(current)
  end

  # Revenue breakdown (usable with or without a contract)
  def revenue_summary
    total_revenue_cents = compute_total_revenue
    effective_revenue = course_offering.course_offering_payout&.total_revenue_override_cents || total_revenue_cents
    platform_fee_cents = compute_platform_fee(effective_revenue)
    net_revenue_cents = effective_revenue - platform_fee_cents

    {
      total_revenue_cents: total_revenue_cents,
      platform_fee_cents: platform_fee_cents,
      net_revenue_cents: net_revenue_cents
    }
  end

  private

  # The run's payout: its only one, or the latest part.
  def current = course_offering.course_offering_payout

  def summary_attributes(result)
    {
      total_revenue_cents: result[:total_revenue_cents],
      platform_fee_cents: result[:platform_fee_cents],
      net_revenue_cents: result[:net_revenue_cents]
    }.merge(result.slice(:earned_through_at))
  end

  # A line item's amount is only ever revised if nothing has moved for it: not
  # paid by hand, and not on a run that already paid out.
  def revisable?(line_item)
    return false if line_item.paid?

    contribution = PayoutContribution.find_by(source: line_item)
    contribution.nil? || !contribution.payout_batch_item&.paid?
  end

  def drop_line_item(line_item)
    return unless revisable?(line_item)

    PayoutContribution.find_by(source: line_item)&.destroy
    line_item.destroy!
  end

  # Re-amount a calculator-derived item from the new net; leave a typed-in one.
  def rederive_line_item(line_item, result)
    return unless revisable?(line_item)

    return unless auto_derived?(line_item)

    fresh = result[:line_items].find { |attrs| same_line?(attrs, line_item) }
    if fresh.nil? || fresh[:amount_cents] <= 0
      drop_line_item(line_item)
    elsif fresh[:amount_cents] != line_item.amount_cents
      PayoutContribution.find_by(source: line_item)&.destroy
      line_item.update!(amount_cents: fresh[:amount_cents], calculation_details: fresh[:calculation_details])
    end
  end

  # Items the calculator itself produced carry the split they came from; a
  # hand-entered instructor amount (pay_instructors) or a manual line does not.
  def auto_derived?(line_item)
    details = (line_item.calculation_details || {}).to_h.with_indifferent_access
    case details["type"]
    when "contract_revenue_share", "contract_flat_fee" then true
    when "instructor" then details["payout_type"].present?
    when "session_instructor" then true
    else false
    end
  end

  def same_line?(attrs, line_item)
    attrs[:payee_type] == line_item.payee_type && attrs[:payee_id] == line_item.payee_id &&
      attrs.dig(:calculation_details, :show_id) == (line_item.calculation_details || {})["show_id"]
  end

  # Pull the payout's own contributions (the org remainder) off an open run.
  def release_from_open_run(payout)
    PayoutContribution.where(source: payout).find_each do |contribution|
      contribution.destroy unless contribution.payout_batch_item&.paid?
    end
  end

  def compute(payout = current)
    return compute_part(payout) if parts? && !whole_run?(payout)

    total_revenue_cents = compute_total_revenue
    effective_revenue = payout&.total_revenue_override_cents || total_revenue_cents
    platform_fee_cents = compute_platform_fee(effective_revenue)
    net_revenue_cents = effective_revenue - platform_fee_cents
    line_items = build_line_items(net_revenue_cents)

    {
      total_revenue_cents: total_revenue_cents,
      platform_fee_cents: platform_fee_cents,
      net_revenue_cents: net_revenue_cents,
      total_payout_cents: line_items.sum { |li| li[:amount_cents] },
      line_items: line_items
    }
  end

  # One part of a run paid after each session: everything the run has
  # earned by the part's reach, less what the parts before it covered. A
  # refund can leave a part with less than nothing to its name; the next
  # part then starts from there, so the refund comes out of what is still
  # to be paid.
  def compute_part(payout)
    reach = payout&.closed? && payout.earned_through_at ? payout.earned_through_at : Time.current
    earned = CourseRunEarned.new(course_offering, as_of: reach)
    earlier = earlier_parts(payout)

    total_revenue_cents = earned.revenue_cents - earlier.sum { |part| part.total_revenue_cents.to_i }
    platform_fee_cents = earned.fee_cents - earlier.sum { |part| part.platform_fee_cents.to_i }
    covered = earlier.flat_map { |part| part.line_items.to_a }.group_by { |li| line_key(li.payee_type, li.payee_id, li.calculation_details || {}) }

    line_items = build_line_items(earned.net_cents, fraction: earned.fraction, show_ids: earned.passed.map(&:id)).filter_map do |attrs|
      before = covered.fetch(line_key(attrs[:payee_type], attrs[:payee_id], attrs[:calculation_details]), []).sum { |li| li.amount_cents.to_i }
      amount = attrs[:amount_cents] - before
      next unless amount.positive?

      attrs.merge(amount_cents: amount, calculation_details: attrs[:calculation_details].merge(
        sessions_passed: earned.passed.size, sessions_total: earned.total, paid_before_cents: before
      ))
    end

    {
      total_revenue_cents: total_revenue_cents,
      platform_fee_cents: platform_fee_cents,
      net_revenue_cents: total_revenue_cents - platform_fee_cents,
      total_payout_cents: line_items.sum { |li| li[:amount_cents] },
      line_items: line_items,
      earned_through_at: reach
    }
  end

  # A payout from before runs were paid in parts that has already moved
  # (a line paid, or in a payout run): it covers the whole run, and stays so.
  def whole_run?(payout)
    payout&.persisted? && payout.earned_through_at.nil? && payout.closed?
  end

  def earlier_parts(payout)
    number = payout&.part_number
    course_offering.course_offering_payouts.select { |part| part.persisted? && part != payout && (number.nil? || part.part_number < number) }
  end

  def line_key(payee_type, payee_id, details)
    details = details.to_h.with_indifferent_access
    [ payee_type, payee_id, details["type"], details["show_id"] ]
  end

  # Everyone the deal pays out of net_revenue_cents. For a part, fraction is
  # how far through the run it reaches (an amount for the whole run is paid
  # that far), and show_ids are the sessions that are over.
  def build_line_items(net_revenue_cents, fraction: 1, show_ids: nil)
    contract = course_offering.contract
    line_items = if contract&.revenue_share?
      build_revenue_share_line_items(net_revenue_cents)
    elsif contract&.ticket_revenue_minus_fee?
      build_flat_fee_line_items(net_revenue_cents, fraction)
    else
      # No revenue contract — pay instructors per their standalone per-run split.
      build_standalone_instructor_line_items(net_revenue_cents, fraction)
    end
    # What a date pays its own instructor is owed whatever the run's split
    # or contract says: a line of its own for each person and date.
    line_items + build_session_instructor_line_items(show_ids)
  end

  def compute_total_revenue
    # Refunded registrations already leave the `confirmed` scope, so the money we
    # actually kept is just the confirmed sum — don't subtract refunds again.
    course_offering.course_registrations.confirmed.sum(:amount_cents)
  end

  # The fees these registrations ACTUALLY gave up (stored per registration),
  # not a re-computed rate, so it stays what was really taken.
  def compute_platform_fee(_effective_revenue)
    course_offering.course_registrations.confirmed.sum(:cocoscout_fee_cents)
  end

  def build_revenue_share_line_items(net_revenue_cents)
    contract = course_offering.contract
    contractor_pct = contract.contractor_share_percentage
    contractor_amount = (net_revenue_cents * contractor_pct / 100.0).round

    [ {
      # Pay the contractor's linked Person — the identity that holds the Stripe
      # Connect account and ledger (a Contractor record has no stripe_account_id).
      payee_type: "Person",
      payee_id: contract.contractor&.person_id,
      amount_cents: contractor_amount,
      label: contract.contractor_name,
      calculation_details: {
        type: "contract_revenue_share",
        contract_id: contract.id,
        share_percentage: contractor_pct,
        org_share_percentage: contract.revenue_share_percentage,
        net_revenue_cents: net_revenue_cents
      }
    } ]
  end

  # Standalone (no-contract) course: each instructor with a configured split gets
  # a line item paid to their Person (holds the Stripe account).
  def build_standalone_instructor_line_items(net_revenue_cents, fraction = 1)
    course_offering.course_offering_instructors.filter_map do |coi|
      amount = coi.payout_amount_cents(net_revenue_cents)
      amount = (amount * fraction).round if coi.payout_type == "flat"
      next if amount <= 0 || coi.person_id.nil?

      {
        payee_type: "Person",
        payee_id: coi.person_id,
        amount_cents: amount,
        label: coi.person.name,
        calculation_details: {
          type: "instructor",
          instructor_person_id: coi.person_id,
          payout_type: coi.payout_type,
          net_revenue_cents: net_revenue_cents
        }
      }
    end
  end

  # A date with its own instructors (ShowInstructor) pays each of them what
  # was entered for that date.
  def build_session_instructor_line_items(show_ids = nil)
    rows = ShowInstructor.where(show_id: show_ids || course_offering.offering_shows.select(:id)).where("pay_cents > 0").includes(:person, :show)
    zone = CoursePrices.zone(course_offering.production.organization)
    rows.sort_by { |row| [ row.show.date_and_time, row.position, row.id ] }.map do |row|
      {
        payee_type: "Person",
        payee_id: row.person_id,
        amount_cents: row.pay_cents,
        label: row.person.name,
        calculation_details: {
          type: "session_instructor",
          show_id: row.show_id,
          kind: row.kind,
          date_words: row.show.date_and_time.in_time_zone(zone).strftime("%B %-d"),
          instructor_person_id: row.person_id
        }
      }
    end
  end

  def build_flat_fee_line_items(net_revenue_cents, fraction = 1)
    contract = course_offering.contract
    fee_cents = (contract.flat_fee_amount * 100 * fraction).round
    contractor_amount = [ net_revenue_cents - fee_cents, 0 ].max

    [ {
      # Pay the contractor's linked Person (holds the Stripe account + ledger).
      payee_type: "Person",
      payee_id: contract.contractor&.person_id,
      amount_cents: contractor_amount,
      label: contract.contractor_name,
      calculation_details: {
        type: "contract_flat_fee",
        contract_id: contract.id,
        flat_fee_cents: fee_cents,
        org_keeps_cents: [ fee_cents, net_revenue_cents ].min,
        net_revenue_cents: net_revenue_cents
      }
    } ]
  end
end
