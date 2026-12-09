# frozen_string_literal: true

# Everything My Payments shows one person, worked out once (Tim, 2026-10-10:
# after a few months of weekly pay the page was a list of everything ever
# earned, minus a lump "already paid out").
#
# In the payee's words (Tim, 2026-10-15): waiting for approval, approved, on
# its way, deposited. "Paid" on our side only means we sent it; the bank
# deposit follows a couple of business days later, so nothing here says paid
# until the payout provider says deposited.
#
#   coming   what hasn't been sent yet, by where it stands: going out now (a
#            run being funded: on its way), approved in the next payout run
#            (a draft), or approved but in no run yet (plus hours waiting for
#            approval). Every group is its line items, with charges taken out
#            of a share listed under it. The groups add up to the ledger
#            balance plus pending hours.
#   payments what's been sent, newest first: each payment with the lines it
#            covered and where it stands (on its way, deposited, or sent when
#            no word came), so a deposit says what it was for.
class MyPaymentsSummary
  # One thing they're paid for. deductions: Lines taken out of it (negative).
  # contract: the Contract it's paid under, for its tag (Tim, 2026-11-22).
  Line = Data.define(:label, :detail, :cents, :deductions, :tag, :contract) do
    def initialize(detail: nil, deductions: [], tag: nil, contract: nil, **rest) = super(detail:, deductions:, tag:, contract:, **rest)
    def net_cents = cents + deductions.sum(&:cents)
  end

  # A batch of coming money: kind :on_its_way, :queued, :owed, :waiting, or
  # :contract (a contract's payments not on a payout run yet).
  Group = Data.define(:kind, :org, :when_text, :lines, :total_cents)

  # One payment sent. kind: run / show / hours / offset (the receipt kinds).
  # stage (run payments only): :on_its_way, :deposited or :sent
  # (PayoutBatchItem#deposit_stage); expected_on / deposited_on its dates.
  Payment = Data.define(:kind, :id, :org, :paid_at, :method, :cents, :offset_cents, :lines,
                        :stage, :expected_on, :deposited_on) do
    def initialize(stage: nil, expected_on: nil, deposited_on: nil, **rest) = super(stage:, expected_on:, deposited_on:, **rest)
    def title = lines.first&.label || "Payment"
    def more_count = [ lines.size - 1, 0 ].max
    def on_its_way? = stage == :on_its_way
  end

  HISTORY_LIMIT = 150
  # The payout provider wants a payee's date of birth and SSN last four once
  # their pay reaches $3,000, and pauses it until they're in; My Payments
  # says so from $2,000 (after-V1 #2).
  DETAILS_DUE_AT_CENTS = 300_000
  DETAILS_HEADS_UP_CENTS = 200_000

  attr_reader :person

  def initialize(person)
    @person = person
  end

  # --- Coming to you ---------------------------------------------------------

  def coming_groups
    @coming_groups ||= (run_groups + [ owed_group ].compact)
  end

  def coming_total_cents
    person.payout_balance_cents + pending_hours_cents
  end

  # Going out now (a run being funded) or sent and not yet deposited.
  def on_its_way_groups = coming_groups.select { |g| g.kind == :on_its_way }
  def on_its_way_payments = payments.select(&:on_its_way?)

  def on_its_way_cents
    on_its_way_groups.sum(&:total_cents) + on_its_way_payments.sum(&:cents)
  end

  # The organizations of their own that their contracts live in, each with
  # who pays it: what My Payments points to instead of listing contract
  # payments. [organization, [payer names]], by name.
  def contract_homes
    @contract_homes ||= begin
      payers = Contract.where(id: contract_home_ids.keys).includes(:organization).group_by { |contract| contract_home_ids[contract.id] }
      Organization.where(id: payers.keys).order(:name).map { |home| [ home, payers[home.id].map { |c| c.organization.name }.uniq.sort ] }
    end
  end

  # { contract id => the organization of theirs it is connected to }, for
  # the live contracts that pay this person.
  def contract_home_ids
    @contract_home_ids ||= begin
      managed = ContractConnections.managed_organization_ids(person.user)
      contract_ids = Contract.joins(:contractor).where(contractors: { person_id: person.id }).where.not(status: %w[draft cancelled]).select(:id)
      managed.empty? ? {} : ContractConnection.connected.where(contract_id: contract_ids, linked_organization_id: managed).pluck(:contract_id, :linked_organization_id).to_h
    end
  end

  # Approved or waiting for approval: not sent yet.
  def still_to_come_groups = coming_groups.reject { |g| g.kind == :on_its_way } + contract_groups

  def still_to_come_cents
    coming_total_cents - on_its_way_groups.sum(&:total_cents) + contract_groups.sum(&:total_cents)
  end

  # Each contract's payments to them not on a payout run yet (Tim,
  # 2026-11-22): they earn nothing in the ledger until they join a run, so
  # the balance above can't show them. One group per contract, each line
  # with where it stands. A contract that lives in an organization of their
  # own is that organization's, listed in its Money and not here (Tim,
  # 2026-12-08: "My payments is for her as a performer"): only a contract
  # that lives nowhere yet is still shown.
  def contract_groups
    @contract_groups ||= ContractPayment.joins(contract: :contractor).where(contractors: { person_id: person.id })
                                        .direction_outgoing.where(status: %w[pending overdue])
                                        .where.missing(:payout_contribution)
                                        .includes(contract: :organization).order(:due_date).to_a
                                        .reject { |p| contract_home_ids.key?(p.contract_id) }
                                        .group_by(&:contract).map do |contract, pays|
      lines = pays.map do |p|
        Line.new(label: self.class.payee_words(p.description.presence || "Payment"),
                 detail: (p.awaiting_amount? ? contract.guarantee_amount_label(p) || "Worked out after the show" : nil),
                 cents: (p.awaiting_amount? ? 0 : (p.amount.to_d * 100).round), tag: p.payee_stage.words, contract: contract)
      end
      Group.new(kind: :contract, org: contract.organization&.name,
                when_text: "Under your contract for #{contract.production_name.presence || contract.organization&.name}",
                lines: lines, total_cents: lines.sum(&:cents))
    end
  end

  # Everything sent to their bank account through CocoScout, ever: what the
  # provider counts toward its $3,000.
  def sent_total_cents
    @sent_total_cents ||= PayoutBatchItem.where(payee: person, status: "paid").sum(:amount_cents)
  end

  # Time to add the two details: the account says more is coming due, and
  # their pay is close to the point the provider asks for it.
  def details_heads_up?
    person.payout_details_due && person.can_receive_payouts? && sent_total_cents >= DETAILS_HEADS_UP_CENTS
  end

  # Past payments: everything sent that isn't still on its way.
  def past_payments = payments.reject(&:on_its_way?)

  # --- Paid ------------------------------------------------------------------

  # The newest HISTORY_LIMIT. Each kind reads only its own newest that many,
  # so years of weekly pay cost what one year does.
  def payments
    @payments ||= (run_payments + show_payments + hours_payments + offset_payments + contract_payments_by_hand)
                  .reject { |p| p.cents <= 0 && p.offset_cents.to_i <= 0 }
                  .sort_by { |p| p.paid_at&.to_time || Time.at(0) }.reverse.first(HISTORY_LIMIT)
  end

  # Everything sent in the year, added up where it's stored: the history
  # above stops at HISTORY_LIMIT, and a total that stopped with it came up
  # short for anyone paid more often than that.
  def paid_this_year_cents(year = Date.current.year)
    span = Time.zone.local(year).all_year
    runs = PayoutBatchItem.where(payee: person, status: "paid", paid_at: span).where("amount_cents > 0").sum(:amount_cents)
    shows = ShowPayoutLineItem.where(payee: person, manually_paid: true)
                              .where("COALESCE(paid_at, manually_paid_at) BETWEEN ? AND ?", span.begin, span.end)
                              .where("amount > COALESCE(advance_deduction, 0)")
                              .sum(Arel.sql("ROUND((amount - COALESCE(advance_deduction, 0)) * 100)")).to_i
    hours = offline_hours.where(offline_paid_at: span).sum { |e| [ hours_cents(e), 0 ].max }
    by_hand = contracts_paid_by_hand.where(paid_date: span.begin.to_date..span.end.to_date).sum(:amount)
    runs + shows + hours + (by_hand.to_d * 100).round.to_i
  end

  # Payee words for a line written from the organization's side:
  # "Oct 8 — 50% to them" is their 50% share.
  def self.payee_words(text)
    text.to_s.sub(/(\d+(?:\.\d+)?%) to them\b/, 'your \1 share')
  end

  private

  # One group per payout run item still to be paid: funded runs first.
  def run_groups
    unpaid_items.sort_by { |i| [ i.payout_batch.in_flight? ? 0 : 1, i.payout_batch.created_at ] }.map do |item|
      batch = item.payout_batch
      lines = item_lines(item)
      when_text =
        if batch.in_flight?
          "Expected in your bank about #{batch.expected_deposit_range.first.strftime('%a, %b %-d')}"
        elsif batch.payday
          "Goes out #{batch.payday.strftime('%a, %b %-d')}"
        else
          "Goes out with the next payout run"
        end
      Group.new(kind: batch.in_flight? ? :on_its_way : :queued, org: batch.organization&.name,
                when_text: when_text, lines: lines, total_cents: item.amount_cents)
    end
  end

  # Earned but in no run yet, plus hours a manager hasn't approved. What the
  # lines can't explain (an advance still to repay, an old adjustment) is one
  # line of its own, so the group adds up to the balance.
  def owed_group
    staged = unpaid_items.sum(&:amount_cents)
    owed = person.payout_balance_cents - staged
    lines = unstaged_earning_lines
    rest = owed - lines.sum(&:cents)
    lines << Line.new(label: rest.negative? ? "Advances to repay" : "Earlier balance", cents: rest) unless rest.zero?
    lines += pending_hours_lines
    return nil if lines.empty?

    Group.new(kind: lines.all?(&:tag) ? :waiting : :owed, org: nil, when_text: nil, lines: lines,
              total_cents: owed + pending_hours_cents)
  end

  def unpaid_items
    @unpaid_items ||= PayoutBatchItem.where(payee: person, status: %w[pending failed])
                                     .joins(:payout_batch)
                                     .where(payout_batches: { status: PayoutBatchService::UNSETTLED_BATCH_STATUSES })
                                     .includes(payout_contributions: :source, payout_batch: :organization).to_a
  end

  # A run item's lines: each contribution, with the charges taken out of a
  # share under it. Anything the lines don't explain (the run netting an
  # advance) is its own line, so the lines add up to the deposit.
  def item_lines(item)
    contributions = item.payout_contributions.reject(&:excluded_from_payout)
    return [ Line.new(label: "Balance payout", cents: item.amount_cents) ] if contributions.empty?

    lines = PayoutContribution.with_deductions(contributions).map do |c, taken|
      Line.new(label: self.class.payee_words(c.label), detail: dates_text(c.covered_date_range(hours_spans: hours_spans)), cents: c.amount_cents,
               deductions: taken.map { |d| Line.new(label: d.deduction_label, cents: d.amount_cents) },
               contract: (c.source.contract if c.source.is_a?(ContractPayment)))
    end
    rest = item.amount_cents - lines.sum(&:net_cents)
    lines << Line.new(label: rest.negative? ? "Advance repaid" : "Earlier balance", cents: rest) unless rest.zero?
    lines
  end

  # The first and last hour worked in each payout run they were in, read
  # once: a "Worked hours" line says which days it covers.
  def hours_spans
    @hours_spans ||= StaffTimeEntry.where(person_id: person.id).where.not(payout_batch_id: nil).group(:payout_batch_id)
                                   .pluck(:payout_batch_id, Arel.sql("MIN(started_at)"), Arel.sql("MAX(started_at)"))
                                   .to_h { |id, min, max| [ id, [ min, max ] ] }
  end

  # Show payouts worked out but not put in a run or paid by hand yet. The
  # database leaves out the ones already paid or in a run, which after a
  # while is nearly all of them.
  def unstaged_earning_lines
    PayoutLedgerEntry.where(payee: person, entry_type: "earning", source_type: "ShowPayoutLineItem").where.not(amount_cents: 0)
                     .joins("JOIN show_payout_line_items ON show_payout_line_items.id = payout_ledger_entries.source_id")
                     .where("show_payout_line_items.manually_paid = FALSE")
                     .where("NOT EXISTS (SELECT 1 FROM payout_contributions WHERE payout_contributions.source_type = 'ShowPayoutLineItem' " \
                            "AND payout_contributions.source_id = show_payout_line_items.id)")
                     .includes(:organization, source: [ :payout_contribution, { show_payout: { show: :production } } ])
                     .order(:occurred_at).filter_map do |entry|
      li = entry.source
      next if li.nil? || li.paid? || li.payout_contribution.present? || entry.amount_cents.zero?

      show = li.show_payout&.show
      Line.new(label: show&.production&.name || "Show payout", detail: show&.date_and_time&.strftime("%B %-d, %Y"),
               cents: entry.amount_cents)
    end
  end

  # Hours awaiting a manager's approval, at their rate (an inactive
  # membership keeps its rates).
  def pending_hours_lines
    @pending_hours_lines ||= begin
      members = staff_members
      StaffTimeEntry.where(person_id: person.id).pending
                    .includes(:organization, shift_assignment: { shift: :house_role }).chronological.map do |e|
        member = members[e.organization_id]
        cents = member ? member.amount_cents_for(e.effective_house_role, hours: e.hours) : 0
        Line.new(label: hours_label(e), detail: [ e.organization&.name, e.started_at&.strftime("%B %-d, %Y") ].compact.join(" · "),
                 cents: cents, tag: "Waiting for approval")
      end
    end
  end

  def pending_hours_cents
    pending_hours_lines.sum(&:cents)
  end

  def hours_label(entry)
    hrs = ActiveSupport::NumberHelper.number_to_rounded(entry.hours, precision: 2, strip_insignificant_zeros: true)
    role = entry.shift&.house_role&.name
    base = role ? "#{role} shift" : (entry.source == "manual" ? "Additional time" : "Shift")
    "#{base} · #{hrs}h"
  end

  # --- Payments --------------------------------------------------------------

  def run_payments
    first_paid_at = PayoutBatchItem.where(payee: person, status: "paid").minimum(:paid_at)
    PayoutBatchItem.where(payee: person, status: "paid").where("amount_cents > 0").order(paid_at: :desc).limit(HISTORY_LIMIT)
                   .includes(payout_contributions: :source, payout_batch: :organization).map do |item|
      item.first_payment = item.paid_at.present? && item.paid_at <= first_paid_at
      Payment.new(kind: "run", id: item.id, org: item.payout_batch.organization&.name, paid_at: item.paid_at,
                  method: "stripe", cents: item.amount_cents, offset_cents: nil, lines: item_lines(item),
                  stage: item.deposit_stage, expected_on: item.expected_deposit_date, deposited_on: item.deposited_at&.to_date)
    end
  end

  # Show payouts paid by hand (Zelle, Venmo…); run-paid ones are in their deposit.
  def show_payments
    ShowPayoutLineItem.where(payee: person, manually_paid: true).not_removed
                      .order(Arel.sql("COALESCE(paid_at, manually_paid_at) DESC NULLS LAST")).limit(HISTORY_LIMIT)
                      .includes(show_payout: { show: { production: :organization } }).map do |li|
      show = li.show_payout&.show
      deductions = li.advance_deduction.to_f.positive? ? [ Line.new(label: "Advance repaid", cents: -(li.advance_deduction.to_d * 100).round) ] : []
      Payment.new(kind: "show", id: li.id, org: show&.production&.organization&.name, paid_at: li.paid_at || li.manually_paid_at,
                  method: li.payment_method, cents: (li.net_amount.to_d * 100).round, offset_cents: nil,
                  lines: [ Line.new(label: show&.production&.name || "Show payout", detail: show&.date_and_time&.strftime("%B %-d, %Y"),
                                    cents: (li.amount.to_d * 100).round, deductions: deductions) ])
    end
  end

  # Staff hours settled outside CocoScout.
  def hours_payments
    offline_hours.order(offline_paid_at: :desc).limit(HISTORY_LIMIT).map do |e|
      cents = hours_cents(e)
      label = e.offline_reimbursement_only? ? "Reimbursement" : hours_label(e)
      Payment.new(kind: "hours", id: e.id, org: e.organization&.name, paid_at: e.offline_paid_at, method: nil,
                  cents: cents, offset_cents: nil,
                  lines: [ Line.new(label: label, detail: [ e.started_at&.strftime("%B %-d, %Y"), e.offline_payment_note.presence ].compact.join(" · "),
                                    cents: cents) ])
    end
  end

  def offline_hours
    StaffTimeEntry.where(person_id: person.id).where.not(offline_paid_at: nil)
                  .includes(:organization, :house_role, shift_assignment: { shift: :house_role })
  end

  # What an offline settlement handed over: the amount recorded, else the
  # hours at their rate.
  def hours_cents(entry)
    return entry.offline_total_cents if entry.offline_total_cents

    member = staff_members[entry.organization_id]
    member ? member.amount_cents_for(entry.effective_house_role, hours: entry.hours) : 0
  end

  def staff_members
    @staff_members ||= OrganizationStaffMember.where(person_id: person.id)
                                              .includes(staff_role_qualifications: :house_role).index_by(&:organization_id)
  end

  # A share that went wholly toward what they owed: nothing deposited.
  def offset_payments
    ContractPayment.joins(contract: :contractor).where(contractors: { person_id: person.id })
                   .direction_outgoing.status_paid.where(payment_method: "offset")
                   .order(paid_date: :desc).limit(HISTORY_LIMIT)
                   .includes(contract: :organization).map do |share|
      cents = (share.amount.to_d * 100).round
      label = "#{share.contract.production_name.presence || share.contract.contractor_name} — #{self.class.payee_words(share.display_name)}"
      paid_down = self.class.offset_paid_down(share).map { |c| Line.new(label: c.display_name, cents: -(c.amount.to_d * 100).round) }
      paid_down = [ Line.new(label: "Went toward what you owe", cents: -cents) ] if paid_down.empty?
      Payment.new(kind: "offset", id: share.id, org: share.contract.organization&.name, paid_at: share.paid_date,
                  method: "offset", cents: 0, offset_cents: cents,
                  lines: [ Line.new(label: label, cents: cents, deductions: paid_down) ])
    end
  end

  # Contract payments the organization paid them by hand (cash, check,
  # another way): no payout run, so no deposit; listed so the contract's pay
  # is all here (Tim, 2026-11-22). kind "contract".
  def contract_payments_by_hand
    contracts_paid_by_hand.order(paid_date: :desc).limit(HISTORY_LIMIT).includes(contract: :organization).map do |payment|
      cents = (payment.amount.to_d * 100).round
      Payment.new(kind: "contract", id: payment.id, org: payment.contract.organization&.name, paid_at: payment.paid_date,
                  method: payment.payment_method, cents: cents, offset_cents: nil,
                  lines: [ Line.new(label: self.class.payee_words(payment.description.presence || "Payment"), cents: cents, contract: payment.contract) ])
    end
  end

  def contracts_paid_by_hand
    ContractPayment.joins(contract: :contractor).where(contractors: { person_id: person.id })
                   .direction_outgoing.status_paid.where(payment_method: ContractPayment::OFFLINE_PAYOUT_METHODS)
  end

  # The charges a share settled by offset paid down: settled by deduction on
  # the same run (the share's reference names it).
  def self.offset_paid_down(share)
    run_id = share.reference_number.to_s[/run #(\d+)/, 1]
    return [] unless run_id

    share.contract.contract_payments.direction_incoming.status_paid
         .where(payment_method: "payout_deduction", reference_number: "offset_run_#{run_id}").order(:due_date, :id).to_a
  end

  def dates_text(range)
    return nil if range.blank?

    min, max = range.map(&:to_date)
    min == max ? min.strftime("%B %-d, %Y") : "#{min.strftime('%b %-d')} – #{max.strftime('%b %-d, %Y')}"
  end
end
