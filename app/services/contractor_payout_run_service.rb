# frozen_string_literal: true

# Adds an outgoing contract payment to the organization's open *performer* payout
# run — contractors ride the same run as performers so the whole thing is funded
# by one ACH debit (no separate contractor run to fund). One PayoutBatchItem per
# contractor (their running total = one Stripe transfer), with a
# PayoutContribution per contract payment. Each contribution posts an `earning`
# ledger entry (so the contractor's balance reflects it); the item posts the
# single debiting `payout` entry when paid, netting to zero. Contractors don't
# trigger the $3/performer charge (that's gated to Person payees).
#
# Idempotent per contract payment (unique source). Only outgoing, pending,
# priced payments to a contractor backed by a Person are added — a bank isn't
# required to stage them, exactly as with performers: the run parks an unbanked
# payee on "Waiting on bank info" and pays them the moment the bank lands.
class ContractorPayoutRunService
  # washed: the contractor's charges ate the whole share, so nothing rides the
  # run — the share settled as an offset (no bank needed: no money moves).
  Result = Struct.new(:batch, :added, :error, :washed, keyword_init: true)

  class << self
    def add_contract_payment!(contract_payment, added_by: nil)
      contractor = contract_payment.contract&.contractor
      return failure("This payment isn't linked to a contractor.") unless contractor
      return failure("Only outgoing payments (money you owe) can go in a payout run.") unless contract_payment.direction_outgoing?
      return failure("This payment is already settled.") unless contract_payment.status_pending?

      cents = (contract_payment.amount.to_d * 100).round
      return failure("Set an amount on this payment before paying it.") if cents <= 0

      # The payee is the contractor's own organization when it has a
      # CocoScout balance, which the share is paid into
      # (ContractConnections.pay_target; no bank is involved), and otherwise
      # the contractor's explicitly-linked Person (the identity that holds
      # the Stripe account + ledger): the bank account they already have.
      payee = ContractConnections.pay_target(contract_payment.contract) || contractor.person
      return failure("Link a person to #{contractor.name} first, then they can connect a bank and be paid.") unless payee

      if (existing = PayoutContribution.find_by(source: contract_payment))
        return Result.new(batch: existing.payout_batch, added: false, error: "already_added")
      end

      batch = nil
      ActiveRecord::Base.transaction do
        organization = contractor.organization
        batch = PayoutBatch.open_for(organization, created_by: added_by)

        item = batch.items.find_by(payee: payee) ||
               batch.items.create!(payee: payee, amount_cents: cents, status: "pending")

        contribution = PayoutContribution.create!(
          payout_batch: batch, payout_batch_item: item, payee: payee,
          source: contract_payment, amount_cents: cents,
          label: label_for(contract_payment), description: contractor.name
        )
        PayoutLedgerEntry.post!(
          organization: organization, payee: payee, entry_type: "earning",
          amount_cents: cents, source: contribution,
          description: "Contract payment: #{label_for(contract_payment)}", occurred_at: Time.current
        )
        # Services this contract agreed to settle out of the payout net here,
        # now that there's a share to net against.
        apply_service_deductions!(batch, item, contract_payment, contribution, payee, organization)

        # A full wash (deductions ate the whole share) may have removed the
        # contribution — and its item along with it — inside the netting.
        if PayoutBatchItem.exists?(item.id)
          item.reload.settle_amount!
        end
        batch.recalculate_total!
      end

      Result.new(batch: batch, added: true, washed: contract_payment.status_paid?)
    end

    # Take a contract payment back out of a draft run (Tim, 2026-10-11: Pavlov
    # sold another ticket after their $240 share went in, and there was no way
    # to take it out). Its line goes, and so do the charges netted out of it on
    # that run, which go back to owed (PayoutContribution#undo_contract_deduction);
    # their ledger lines go with their contributions. Then the payment catches
    # up with ticket sales since, which a payment in a run never does.
    # submitted: true is "Take back" on a run that's waiting on the payee's
    # bank (PayoutRunRelease): the same undoing, on a run that's been sent but
    # hasn't paid this payee.
    def remove_contract_payment!(contract_payment, submitted: false)
      contribution = contract_payment.payout_contribution
      return failure("This payment isn't in a payout run.") unless contribution
      batch = contribution.payout_batch
      unless (batch.open? || submitted) && !contribution.payout_batch_item&.paid?
        return failure("This payout run has been sent, so its payments can't come out.")
      end

      ActiveRecord::Base.transaction do
        netted = PayoutContribution.where(payout_batch_item_id: contribution.payout_batch_item_id, source_type: "ContractPayment")
                                   .where("amount_cents < 0").includes(:source)
                                   .select { |c| c.source&.contract_id == contract_payment.contract_id }
        # The charges first, so the item never sits below zero while the share goes.
        netted.each(&:destroy!)
        contribution.reload.destroy!
        batch.reload.recalculate_total! if PayoutBatch.exists?(batch.id)
      end

      contract = contract_payment.contract
      contract.shows_for_payment(contract_payment.reload).each { |show| ContractPaymentSyncService.new(show).call }
      Result.new(batch: batch, added: false)
    end

    # Bring a payment in a draft run up to date with ticket sales: out and back
    # in, so its line, its netted charges and its ledger all match the new
    # amount.
    def refresh_contract_payment!(contract_payment)
      removed = remove_contract_payment!(contract_payment)
      return removed if removed.error

      add_contract_payment!(contract_payment.reload)
    end

    # Net the contract's deduct-from-payout services against the share that just
    # joined this run. Per Tim's design: the deduction hits at settlement,
    # capped at the share — and any remainder a share can't cover stays a
    # payable incoming payment with its pay link, at the reduced amount.
    #
    # Two shapes:
    # - Deductions smaller than the share: each becomes a NEGATIVE contribution
    #   on the item (payee sees gross share + itemized deductions) plus a
    #   negative "adjustment" ledger entry so the net-owed math agrees.
    # - Deductions >= the share (a full wash): nothing rides the run at all.
    #   The share's contribution is reversed and BOTH sides settle explicitly —
    #   the outgoing share paid "by offset", the services paid by deduction —
    #   because leaving a zero-sum item would let settle_amount!
    #   destroy the trail while the outgoing payment stayed pending and
    #   re-addable, silently costing the org the service fee.
    def apply_service_deductions!(batch, item, outgoing_payment, share_contribution, payee, organization)
      contract = outgoing_payment.contract
      return unless contract

      # Only services due by the time this share settles: an event's settlement
      # covers that event's fee (plus any earlier unpaid ones), never fees for
      # future events that haven't happened yet — those wait for their own
      # settlements.
      cutoff = outgoing_payment.due_date || Date.current
      deductibles = contract.contract_payments
        .status_pending
        .direction_incoming
        .where(settlement_method: "payout_deduction", amount_tbd: false)
        .where(due_date: ..cutoff)
        .order(:due_date, :id)
        .reject { |p| PayoutContribution.exists?(source: p) }
        .select { |p| (p.amount.to_d * 100).round.positive? }
      return if deductibles.empty?

      share_cents = share_contribution.amount_cents
      total_owed = deductibles.sum { |p| (p.amount.to_d * 100).round }

      if total_owed >= share_cents
        settle_as_wash!(batch, outgoing_payment, share_contribution, deductibles, share_cents)
      else
        deduct_within_share!(batch, item, deductibles, payee, organization, contract)
      end
    end

    # The normal case: services cost less than the share, so they ride the run
    # as negative lines and the payee receives the difference.
    def deduct_within_share!(batch, item, deductibles, payee, organization, contract)
      deductibles.each do |payment|
        take = (payment.amount.to_d * 100).round
        contribution = PayoutContribution.create!(
          payout_batch: batch, payout_batch_item: item, payee: payee,
          source: payment, amount_cents: -take,
          label: "#{payment.description.presence || 'Service'} (deducted)",
          description: contract.contractor&.name
        )
        PayoutLedgerEntry.post!(
          organization: organization, payee: payee, entry_type: "adjustment",
          amount_cents: -take, source: contribution,
          description: "Deducted from payout: #{payment.description}", occurred_at: Time.current
        )
        payment.mark_paid_via_deduction!(reference: "payout_run_#{batch.id}")
      end
    end

    # The wash: services eat the whole share. No money moves — the share's
    # contribution (and its earning entry) reverses, the outgoing payment
    # settles as offset, and services settle by deduction up to the share.
    # Whatever the share couldn't cover is a running balance: it stays
    # deducted-from-payout, so the next share keeps chipping it down.
    def settle_as_wash!(batch, outgoing_payment, share_contribution, deductibles, share_cents)
      # Destroying the contribution reverses its earning ledger entry and
      # re-settles (or drops) the item via its after_destroy.
      share_contribution.destroy!
      outgoing_payment.mark_paid!(method: "offset",
                                  reference: "offset against services (run ##{batch.id})")

      remaining = share_cents
      deductibles.each do |payment|
        break if remaining <= 0

        owed = (payment.amount.to_d * 100).round
        take = [ owed, remaining ].min
        carry_balance!(batch, outgoing_payment, payment, owed: owed, take: take) if take < owed
        payment.mark_paid_via_deduction!(reference: "offset_run_#{batch.id}")
        remaining -= take
      end
    end

    # Split a partly covered charge: the original row keeps what the share
    # covered (and settles by deduction), and the remainder becomes a new
    # pending deduct-from-payout row — "Rehearsal balance — Oct 8, 2026" — on
    # the same date and show, so it nets against the next share.
    def carry_balance!(batch, outgoing_payment, payment, owed:, take:)
      money = ->(cents) { ActiveSupport::NumberHelper.number_to_currency(cents / 100.0) }
      balance_description = ContractPayment.balance_description(payment.description, payment.due_date)
      against = outgoing_payment.description.presence || "their payout"

      payment.contract.contract_payments.create!(
        description: balance_description,
        amount: (owed - take) / 100.0,
        direction: "incoming",
        settlement_method: "payout_deduction",
        due_date: payment.due_date,
        show_id: payment.show_id,
        notes: "Balance of #{payment.description} (#{money.call(owed)}): #{money.call(take)} was offset " \
               "against #{against} in payout run ##{batch.id}. Comes out of their next share."
      )
      payment.update!(
        amount: take / 100.0,
        notes: [ payment.notes.presence,
                 "#{money.call(take)} of #{money.call(owed)} offset against #{against}; " \
                 "the #{money.call(owed - take)} balance carries forward as #{balance_description}." ].compact.join("\n")
      )
    end

    private

    def failure(message)
      Result.new(added: false, error: message)
    end

    def label_for(payment)
      contract = payment.contract
      context = contract&.production_name.presence || contract&.contractor_name
      detail = payment.description.presence || "Contract payment"
      [ context, detail ].compact.join(" — ")
    end
  end
end
