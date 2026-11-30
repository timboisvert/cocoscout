# frozen_string_literal: true

# Taking a show payout line off the payout run it's on, whatever state the
# run is in. A draft run: the line just comes off (no money moved). A run
# that's been submitted: the payee's item shrinks or drops, and the money
# the run already set aside for it becomes a PayoutFundingCredit, which the
# organization's next run spends before it debits the bank. No refund and
# no fee: the money never left CocoScout. A paid item is never touched.
#
# Three callers: a line marked paid another way, a line the organization
# removed ("Remove this payout"), and "Take back" on a run that's waiting on
# a payee's bank (Tim, 2026-11-30), which leaves the payee owed.
class PayoutRunRelease
  # Cents released as credit (0 for a draft run or a paid item).
  def self.release!(line_item, contribution, reason:)
    item = contribution&.payout_batch_item
    batch = contribution&.payout_batch
    return 0 if item.nil? || batch.nil? || item.paid?

    funded = batch.funding_status.present? && batch.status != "draft"
    before_cents = item.amount_cents
    contribution.destroy! # resettles the item (shrinks or drops it) and re-totals the run
    after_cents = PayoutBatchItem.find_by(id: item.id)&.amount_cents.to_i
    freed = funded ? before_cents - after_cents : 0

    if freed.positive?
      PayoutFundingCredit.create!(
        organization: batch.organization, amount_cents: freed, source: line_item,
        note: "#{line_item.payee_name} released from payout run ##{batch.id} — #{reason}"
      )
    end
    # A partially paid run whose last waiting item was just released is done.
    PayoutBatchService.finalize_status!(batch.reload) if PayoutBatch.exists?(batch.id) && batch.reload.status == "partially_paid"
    [ freed, 0 ].max
  end

  # "Take back" on a run's page: a performer's show payout, on a run that's
  # been paid except for people who can't be paid yet. Contract payments and
  # staff pay don't come back this way.
  def self.takeable?(contribution)
    batch = contribution.payout_batch
    item = contribution.payout_batch_item
    contribution.source_type == "ShowPayoutLineItem" && contribution.source.present? &&
      batch&.status == "partially_paid" && item.present? && !item.paid? && contribution.amount_cents.positive?
  end

  # Takes this payee's lines for that show off the run. They stay owed.
  def self.take_back!(contribution)
    return 0 unless takeable?(contribution)

    line = contribution.source
    ids = ShowPayoutLineItem.where(show_payout_id: line.show_payout_id, payee_type: line.payee_type, payee_id: line.payee_id).ids
    siblings = PayoutContribution.where(payout_batch_item_id: contribution.payout_batch_item_id,
                                        source_type: "ShowPayoutLineItem", source_id: ids).includes(:source).to_a
    ActiveRecord::Base.transaction do
      siblings.sum { |c| release!(c.source, c, reason: "taken back") }
    end
  end
end
