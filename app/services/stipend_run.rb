# frozen_string_literal: true

# Puts stipend payments on the organization's one open payout run, as staff
# pay (category "staffing": paid as entered, never netted against a
# performer's advances). The run is never submitted here; a manager submits
# it as always (Tim, 2026-12-11).
#
# A stipend paid over (paid ahead past its end) is a negative line that comes
# off the person's next pay on a run, once their pay there covers it.
class StipendRun
  def self.add!(payments, created_by: nil, on: Date.current)
    payments = Array(payments)
    return [] if payments.empty?

    organization = payments.first.organization
    added = []
    ActiveRecord::Base.transaction do
      batch = PayoutBatch.open_for(organization, created_by: created_by)
      payments.each do |payment|
        payment.lock!
        next unless payment.ready_for_run?(on, open_batch_id: batch.id)

        item = batch.items.find_by(payee: payment.person) ||
               batch.items.create!(payee: payment.person, amount_cents: payment.amount_cents, status: "pending")
        contribution_for!(batch, item, payment)
        payment.update!(last_payout_batch_id: batch.id)
        item.settle_amount!
        added << payment
      end
      take_overpaid!(organization, batch)
      batch.recalculate_total!
    end
    added
  end

  # Overpaid stipends waiting to come off someone's pay: each joins the open
  # run where that person's pay on it covers the whole amount.
  def self.take_overpaid!(organization, batch)
    StipendPayment.overpaid.upcoming.not_on_a_run.where(organization: organization).includes(:stipend).find_each do |over|
      item = batch.items.find_by(payee_type: "Person", payee_id: over.person_id)
      next unless item && item.amount_cents > -over.amount_cents

      contribution_for!(batch, item, over)
      over.update!(last_payout_batch_id: batch.id)
      item.settle_amount!
    end
  end

  def self.contribution_for!(batch, item, payment)
    contribution = PayoutContribution.create!(
      payout_batch: batch, payout_batch_item: item, payee: payment.person, category: "staffing",
      source: payment, amount_cents: payment.amount_cents, label: payment.run_label,
      description: payment.stipend.title
    )
    PayoutLedgerEntry.post!(
      organization: batch.organization, payee: payment.person, entry_type: "earning",
      amount_cents: payment.amount_cents, source: contribution,
      description: payment.run_label, occurred_at: Time.current, category: "staffing"
    )
    contribution
  end

  # Taken back off a draft run: the line goes, and the payment waits. It
  # joins the next run (not this one again) unless it is skipped.
  def self.remove!(contribution)
    batch = contribution.payout_batch
    ActiveRecord::Base.transaction do
      contribution.destroy!
      item = contribution.payout_batch_item
      if item && PayoutBatchItem.exists?(item.id)
        item.reload
        item.payout_contributions.reload.empty? ? item.destroy! : item.settle_amount!
      end
      batch.reload.recalculate_total! if PayoutBatch.exists?(batch.id)
    end
  end
end
