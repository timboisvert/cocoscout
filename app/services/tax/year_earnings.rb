# frozen_string_literal: true

module Tax
  # Sums what an org actually paid each person in a calendar year, cash basis
  # (by the date money was paid), for 1099-NEC purposes: staff pay and show
  # pay (performers, contract people paid personally, course instructors)
  # together, since one payer sends one person one 1099 (Tim, 2026-11-22).
  # What a contract pays into the contractor's own organization's CocoScout
  # balance counts toward that contractor's year too (Tim, 2026-12-09: "Yes,
  # count it"; it was left out while paying into a balance was the
  # contractor's choice): nobody chooses where contract pay goes any more,
  # so leaving it out would leave every contractor with a Pro organization
  # without a W-9 request or a 1099.
  #
  # NEC compensation excludes reimbursements — they're not compensation, just
  # expense refunds. Cash tips are already excluded from payouts. Bank returns
  # (ledger reversals) net back out. Payments to a corporation are still
  # included here; Tax::YearRoster decides from the recipient's W-9
  # classification whether a 1099 goes to them.
  #
  # Each result also says what the money was paid as (kind_cents), for the
  # Money → Taxes pages (Tim, 2026-11-28): staff pay, show pay, contract
  # payments, and class pay. A payout line's kind is read from the line
  # itself (PayoutContribution#money_kind); advances and balance payouts
  # count as show pay.
  class YearEarnings
    # Payout contribution labels that are NOT compensation.
    REIMBURSEMENT_LABELS = [ "Reimbursement" ].freeze
    # The line staff tips are paid on (StaffPayRunService): part of the
    # year's pay, and shown on their own on the 1099 from 2026.
    TIPS_LABEL = "Tips"
    CATEGORIES = %w[staffing performer].freeze
    KINDS = %i[staff show contract instructor].freeze
    KIND_BY_MONEY_KIND = { staff: :staff, stipend: :staff, contract: :contract, course: :instructor }.freeze

    Result = Struct.new(:person_id, :paid_cents, :reimbursement_cents, :onchain_cents, :offline_cents, :onchain_return_cents, :kind_cents, :tips_cents, keyword_init: true) do
      def net_cents
        paid_cents
      end

      # { staff: 140_000, show: 120_000 }: what was paid as what, kinds that
      # net to nothing left out. A result built without kinds (a spec's stub)
      # is all show pay.
      def kinds_cents
        kinds = (kind_cents || {}).reject { |_, cents| cents.zero? }
        kinds = { show: paid_cents } if kinds.empty? && paid_cents.to_i.nonzero?
        kinds
      end
    end

    # One line of a person's year, for their page: when, what it was for,
    # how it was paid (:payout_run, :another_way, or :returned by the bank),
    # and whether it counts toward the 1099 (a reimbursement doesn't).
    Payment = Struct.new(:person_id, :on, :kind, :label, :how, :cents, :counted, keyword_init: true)

    def self.for(organization, tax_year)
      new(organization, tax_year).call
    end

    # person_id: narrows everything to one person (their page).
    def initialize(organization, tax_year, person_id: nil)
      @organization = organization
      @tax_year = tax_year.to_i
      @person_id = person_id
      @payments = []
    end

    # Every line behind the totals, newest first. Filled by #call.
    def payments
      call if @results.nil?
      @payments.each_with_index.sort_by { |payment, index| [ payment.on, -index ] }.reverse.map(&:first)
    end

    # { person_id => Result }
    def call
      results = Hash.new do |h, id|
        h[id] = Result.new(person_id: id, paid_cents: 0, reimbursement_cents: 0, onchain_cents: 0, offline_cents: 0,
                           onchain_return_cents: 0, kind_cents: Hash.new(0), tips_cents: 0)
      end
      @payments = []

      each_onchain_payment do |person_id, on, by_kind, reimbursement_cents, labels, how, tips_cents|
        r = results[person_id]
        r.tips_cents += tips_cents
        by_kind.each do |kind, cents|
          r.paid_cents += cents
          r.onchain_cents += cents
          r.kind_cents[kind] += cents
          note(person_id, on, kind, labels[kind], how, cents)
        end
        r.reimbursement_cents += reimbursement_cents
        note(person_id, on, nil, "Reimbursement", :payout_run, reimbursement_cents, counted: false)
      end

      each_onchain_reversal do |person_id, on, by_kind, reimbursement_cents, labels, tips_cents|
        r = results[person_id]
        r.tips_cents -= tips_cents
        by_kind.each do |kind, cents|
          r.paid_cents -= cents
          r.onchain_return_cents += cents
          r.kind_cents[kind] -= cents
          note(person_id, on, kind, labels[kind], :returned, -cents)
        end
        r.reimbursement_cents -= reimbursement_cents
        note(person_id, on, nil, "Reimbursement", :returned, -reimbursement_cents, counted: false)
      end

      each_balance_payment do |person_id, on, cents, label|
        r = results[person_id]
        r.paid_cents += cents
        r.onchain_cents += cents
        r.kind_cents[:contract] += cents
        note(person_id, on, :contract, label, :payout_run, cents)
      end

      each_offline_payment do |person_id, on, reportable_cents, reimbursement_cents, label|
        r = results[person_id]
        r.paid_cents += reportable_cents
        r.offline_cents += reportable_cents
        r.kind_cents[:staff] += reportable_cents
        r.reimbursement_cents += reimbursement_cents
        note(person_id, on, :staff, label, :another_way, reportable_cents)
        note(person_id, on, nil, "Reimbursement", :another_way, reimbursement_cents, counted: false)
      end

      each_offline_contract_payment do |person_id, on, cents, label|
        r = results[person_id]
        r.paid_cents += cents
        r.offline_cents += cents
        r.kind_cents[:contract] += cents
        note(person_id, on, :contract, label, :another_way, cents)
      end

      @results = results
    end

    private

    def note(person_id, on, kind, label, how, cents, counted: true)
      return if cents.zero?

      @payments << Payment.new(person_id: person_id, on: on, kind: kind, label: label.presence, how: how, cents: cents, counted: counted)
    end

    def ledger_entries(entry_type)
      scope = PayoutLedgerEntry.where(organization: @organization, category: CATEGORIES, entry_type: entry_type, payee_type: "Person")
                               .where(occurred_at: year_range)
      scope = scope.where(payee_id: @person_id) if @person_id
      scope
    end

    # Payments through CocoScout pay runs. One `payout` ledger entry per item;
    # its contributions itemize what it was for. Reimbursement components are
    # peeled off so they're not on the 1099.
    def each_onchain_payment
      ledger_entries("payout").find_each do |entry|
        item = entry.source
        # Show pay marked paid another way posts its own payout entry.
        next yield(entry.payee_id, entry.occurred_at, { show: -entry.amount_cents }, 0, {}, :another_way, 0) if item.is_a?(ShowPayoutLineItem)
        next unless item.is_a?(PayoutBatchItem)

        # payout entries are negative
        by_kind, reimbursement, labels, tips = scaled_split(item, entry.category, -entry.amount_cents)
        next if by_kind.nil?

        yield entry.payee_id, entry.occurred_at, by_kind, reimbursement, labels, :payout_run, tips
      end
    end

    # A payout that reached the payee's bank and was rejected — same split,
    # taken back out of the year.
    def each_onchain_reversal
      ledger_entries("reversal").find_each do |entry|
        item = entry.source
        next unless item.is_a?(PayoutBatchItem)

        by_kind, reimbursement, labels, tips = scaled_split(item, entry.category, entry.amount_cents)
        next if by_kind.nil?

        yield entry.payee_id, entry.occurred_at, by_kind, reimbursement, labels, tips
      end
    end

    # Contract payments a payout run paid into the contractor's own
    # organization's CocoScout balance (PayoutBatchService.pay_into_balance!):
    # the run's payee is that organization, and each line counts toward the
    # person its contract pays, less the charges netted out of it on the run.
    # Nothing here is ever sent back by a bank: no bank is involved.
    def each_balance_payment
      entries = PayoutLedgerEntry.where(organization: @organization, category: CATEGORIES, entry_type: "payout", payee_type: "Organization")
                                 .where(occurred_at: year_range)
      entries.find_each do |entry|
        item = entry.source
        next unless item.is_a?(PayoutBatchItem) && item.partner_organization?

        lines = item.payout_contributions.payable.where(category: entry.category, source_type: "ContractPayment")
                    .includes(source: { contract: :contractor })
        lines.group_by { |line| line.source&.contract&.contractor&.person_id }.each do |person_id, mine|
          next if person_id.nil? || (@person_id && person_id != @person_id)

          into = "into #{item.payee.name}#{item.payee.name.to_s.end_with?('s') ? "'" : "'s"} CocoScout balance"
          label = mine.select { |line| line.amount_cents.positive? }.map(&:label).uniq.first(3).join(", ")
          yield person_id, entry.occurred_at, mine.sum(&:amount_cents), [ label.presence, into ].compact.join(", ")
        end
      end
    end

    # Hours the manager marked as already paid outside CocoScout. Wages minus
    # any reimbursement recorded on the entry. When no explicit amount was
    # recorded, price the hours at the member's rate for the entry's role.
    def each_offline_payment
      entries = StaffTimeEntry.where(organization: @organization, offline_paid_at: year_range).where.not(offline_paid_at: nil)
                              .includes(:house_role, shift_assignment: { shift: :house_role })
      entries = entries.where(person_id: @person_id) if @person_id
      members_by_person = @organization.organization_staff_members.where(person_id: entries.map(&:person_id).uniq)
                                       .includes(staff_role_qualifications: :house_role).index_by(&:person_id)
      entries.each do |entry|
        reimbursement = entry.offline_reimbursement_cents.to_i
        wages = if entry.offline_amount_cents.present?
          entry.offline_amount_cents.to_i
        else
          member = members_by_person[entry.person_id]
          member ? member.amount_cents_for(entry.effective_house_role, hours: entry.hours) : 0
        end
        next if wages.zero? && reimbursement.zero?

        role = entry.effective_house_role&.name
        yield entry.person_id, entry.offline_paid_at, wages, reimbursement, [ "Hours", role ].compact.join(", ")
      end
    end

    # Contract payments the organization paid a contractor by hand (cash,
    # check, another way): ContractPayment#pay_offline! posts nothing to the
    # ledger, so they're read from the payments themselves (Tim, 2026-11-22:
    # contractors are in the 1099s). Counted for the contractor's person,
    # whichever organization of theirs the contract lives in.
    def each_offline_contract_payment
      payments = ContractPayment.joins(:contract).where(contracts: { organization_id: @organization.id })
                                .where(direction: "outgoing", status: "paid", payment_method: ContractPayment::OFFLINE_PAYOUT_METHODS,
                                       paid_date: year_range.begin.to_date..year_range.end.to_date)
                                .includes(contract: { contractor: :person })
      payments.each do |payment|
        person = payment.contract.contractor&.person
        next if person.nil?
        next if @person_id && person.id != @person_id

        yield person.id, payment.paid_date.in_time_zone, (payment.amount.to_d * 100).round.to_i, payment.description.presence || "Contract payment"
      end
    end

    # A paid item's lines of the entry's category, scaled to what the entry
    # really moved (a hand-edited ledger entry should never differ from its
    # item, but scale if it does): [{ kind => cents }, reimbursement cents,
    # { kind => "what it was for" }, the part that was tips]. The kinds add up to exactly what the
    # one total would have rounded to, the odd cent going to the largest.
    def scaled_split(item, category, actual_cents)
      reimbursement, by_kind, labels, tips = split_item(item, category)
      reportable = by_kind.values.sum
      gross = reimbursement + reportable
      return nil if gross.zero?

      scale = actual_cents.to_f / gross
      scaled = by_kind.transform_values { |cents| (cents * scale).round }
      odd = (reportable * scale).round - scaled.values.sum
      if odd.nonzero? && scaled.any?
        largest = scaled.max_by { |_, cents| cents.abs }.first
        scaled[largest] += odd
      end
      [ scaled.reject { |_, cents| cents.zero? }, (reimbursement * scale).round, labels, (tips * scale).round ]
    end

    # Sum the payable contributions on a paid batch item, split into
    # reimbursement (not on 1099) and everything else by kind. Excluded
    # contributions (cash tips) are already ignored.
    # Only the lines of the entry's own category: since the runs merged, one
    # item can carry a person's staff pay and show pay, each posting its own
    # payout entry.
    def split_item(item, category)
      reimbursement = 0
      tips = 0
      by_kind = Hash.new(0)
      labels = Hash.new { |h, k| h[k] = [] }
      item.payout_contributions.payable.where(category: category).each do |c|
        if REIMBURSEMENT_LABELS.include?(c.label)
          reimbursement += c.amount_cents
        else
          kind = KIND_BY_MONEY_KIND.fetch(c.money_kind, :show)
          by_kind[kind] += c.amount_cents
          labels[kind] << c.label
          tips += c.amount_cents if c.label == TIPS_LABEL && c.category == "staffing"
        end
      end
      [ reimbursement, by_kind, labels.transform_values { |list| list.uniq.first(3).join(", ") }, tips ]
    end

    def year_range
      Time.zone.local(@tax_year, 1, 1).beginning_of_day..Time.zone.local(@tax_year, 12, 31).end_of_day
    end
  end
end
