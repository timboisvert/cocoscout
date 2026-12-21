# frozen_string_literal: true

# The final settlement for a course payout: who gets paid, how much, and where
# each payment comes from. One source of truth used by both the payout page
# (display) and CoursePayoutRunService (run assembly) so the numbers always agree.
#
# The CocoScout platform fee comes off the top (net revenue). Then:
#
#   * WITH a contract: the contractor gets their contractual share of net (e.g.
#     50% after fees), automatically. Anything paid to an instructor comes out of
#     the CONTRACTOR's half — the org's contractual share is fixed. The org keeps
#     net − contractor_share.  (Scenario 1)
#
#   * WITHOUT a contract: the org keeps everything after fees, minus whatever it
#     chooses to pay an instructor. Instructor pay comes out of the ORG's share.
#     Paying an instructor $0 (or not at all) just means the org keeps it all.
#     (Scenarios 2 & 3)
#
# On the Producer plan (CourseInstructorPay) two more things hold where there
# is no contract. An organization that pays its instructors itself receives
# their pay with its own share, and their lines are never rows here: they are
# by_hand_rows, to be marked paid. One that has CocoScout pay them gives up
# $5.00 per person paid per month from its own share (fee_cents).
class CoursePayoutSettlement
  def initialize(payout)
    @payout = payout
    @organization = payout.course_offering.production.organization
  end

  # [{ payee:, name:, amount_cents:, kind:, source:, is_org: }], positive amounts
  # only, org row last.
  def rows
    @rows ||= build_rows
  end

  # What the organization takes home after everyone else is paid.
  def org_keeps_cents
    contract? ? (net_cents - contract_total) : (net_cents - non_contract_total)
  end

  # What reaches the organization itself: what it keeps, with the pay of
  # anyone it pays (or paid) itself, less the $5.00 for each person CocoScout
  # pays for it.
  def org_receives_cents
    org_keeps_cents + by_hand_lines.sum { |li| li.amount_cents.to_i } - fee_cents
  end

  # Instructor lines the organization pays itself, or marked paid another way.
  # [{ payee:, name:, amount_cents:, kind:, source:, paid: }]
  def by_hand_rows
    by_hand_lines.select { |li| li.amount_cents.to_i.positive? }.map { |li| line_row(li, li.amount_cents.to_i).merge(by_hand: true, paid: li.paid?) }
  end

  # The people CocoScout pays from this payout whose $5.00 comes out of it:
  # anyone already charged for on it, and anyone not charged for yet this
  # month. It is taken when the run is paid, whether or not the person has
  # a bank account yet, so the organization's own share is never sent whole
  # and then owed back.
  def fee_people
    return [] unless CourseInstructorPay.charged?(@organization)

    @fee_people ||= begin
      mine = CourseInstructorPayFee.where(course_offering_payout_id: @payout.id).pluck(:person_id)
      people = through_cocoscout_lines.select { |li| li.amount_cents.to_i.positive? && li.payee.is_a?(Person) }.map(&:payee).uniq
      people.select { |person| mine.include?(person.id) || !CourseInstructorPayFee.charged?(@organization, person) }
    end
  end

  def fee_cents = fee_people.size * CourseInstructorPay::FEE_CENTS

  private

  def build_rows
    result = []

    if contract?
      # Instructor (and any other manual) payments come out of the contractor's
      # half; distribute the deduction across the contract line(s).
      remaining = non_contract_total
      contract_lines.each do |li|
        deduct = [ li.amount_cents.to_i, remaining ].min
        remaining -= deduct
        result << line_row(li, li.amount_cents.to_i - deduct)
      end
    end

    (non_contract_lines - by_hand_lines).each { |li| result << line_row(li, li.amount_cents.to_i) }

    result << org_row(org_receives_cents)
    result.select { |r| r[:amount_cents].positive? }
  end

  def line_row(line_item, amount_cents)
    { payee: line_item.payee, name: line_item.payee_name, amount_cents: amount_cents,
      kind: kind_for(line_item), source: line_item }
  end

  def org_row(amount_cents)
    { payee: @organization, name: @organization.name, amount_cents: amount_cents,
      kind: "Your organization's share", source: @payout, is_org: true }
  end

  def kind_for(line_item)
    case line_item.calculation_details["type"]
    when "contract_revenue_share" then "Contract · #{line_item.calculation_details['share_percentage'].to_i}% share"
    when "contract_flat_fee" then "Contract"
    when "instructor" then "Instructor"
    # What one date pays its own instructor (CourseInstructors).
    when "session_instructor"
      "#{ShowInstructor::KINDS[line_item.calculation_details['kind']] || 'Instructor'} · #{line_item.calculation_details['date_words']}"
    else "Payment"
    end
  end

  def line_items
    @line_items ||= @payout.line_items.to_a
  end

  def contract_lines
    @contract_lines ||= line_items.select { |li| li.calculation_details["type"].to_s.start_with?("contract_") }
  end

  def non_contract_lines
    @non_contract_lines ||= line_items - contract_lines
  end

  def contract_total
    @contract_total ||= contract_lines.sum { |li| li.amount_cents.to_i }
  end

  def non_contract_total
    @non_contract_total ||= non_contract_lines.sum { |li| li.amount_cents.to_i }
  end

  def contract?
    contract_lines.any?
  end

  # Without a contract: a line paid another way than through a payout run,
  # and every instructor's line while the organization pays them itself.
  def by_hand_lines
    @by_hand_lines ||= if contract?
      []
    else
      by_org = CourseInstructorPay.by_the_organization?(@organization)
      non_contract_lines.select { |li| li.paid? ? li.payment_method != "stripe" : by_org }
    end
  end

  def through_cocoscout_lines = line_items - by_hand_lines

  def net_cents
    @payout.net_revenue_cents.to_i
  end
end
