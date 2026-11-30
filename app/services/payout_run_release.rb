# frozen_string_literal: true

# Taking a show payout line off the payout run it's on, whatever state the
# run is in. A draft run: the line just comes off (no money moved). A run
# that's been submitted: the payee's item shrinks or drops, and the money
# the run already set aside for it becomes a PayoutFundingCredit, which the
# organization's next run spends before it debits the bank. No refund and
# no fee: the money never left CocoScout. A paid item is never touched.
#
# release! is for a show payout line that's settled some other way: marked
# paid another way, or removed ("Remove this payout"). take_back! is "Take
# back" on a run that's waiting on a payee's bank (Tim, 2026-11-30), which
# leaves the payee owed, and takes contract payments and staff pay too.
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

  class Error < StandardError; end

  # "Take back" on a run's page (Tim, 2026-11-30): something on a run that's
  # been paid except for people who can't be paid yet. A performer's show
  # payout, a contract payment we owe a contractor, or a person's staff pay.
  # Never an advance, a charge netted out of a share, course money, or money
  # going into an organization's balance.
  def self.take_back_kind(contribution)
    batch = contribution.payout_batch
    item = contribution.payout_batch_item
    return nil unless batch&.status == "partially_paid" && batch.kind != "course" && item.present? && !item.paid?
    return nil if contribution.payee_type == "Organization"
    return :staff_pay if contribution.category == "staffing"
    return nil unless contribution.source.present? && contribution.amount_cents.positive?

    case contribution.source_type
    when "ShowPayoutLineItem" then :show_payout
    when "ContractPayment" then (contribution.source.direction_outgoing? ? :contract_payment : nil)
    end
  end

  def self.takeable?(contribution) = take_back_kind(contribution).present?

  # Takes it off the run the way a draft run would let go of it
  # (PayoutRunRemoval): the payee stays owed, a contract payment's netted
  # charges go back to owed, and staff pay goes back to Pay People. The
  # money the run had set aside becomes credit. Returns the cents of credit.
  def self.take_back!(contribution)
    kind = take_back_kind(contribution)
    return 0 unless kind

    batch = contribution.payout_batch
    item = contribution.payout_batch_item
    before_cents = item.amount_cents
    who = item.payee&.try(:name) || "A payee"
    credit_source = kind == :staff_pay ? nil : contribution.source
    freed = 0

    ActiveRecord::Base.transaction do
      case kind
      when :show_payout
        line = contribution.source
        ids = ShowPayoutLineItem.where(show_payout_id: line.show_payout_id, payee_type: line.payee_type, payee_id: line.payee_id).ids
        PayoutContribution.where(payout_batch_item_id: item.id, source_type: "ShowPayoutLineItem", source_id: ids).each(&:destroy!)
      when :contract_payment
        result = ContractorPayoutRunService.remove_contract_payment!(contribution.source, submitted: true)
        raise Error, result.error if result.error
      when :staff_pay
        PayoutRunRemoval.remove_staff_pay!(item)
      end

      freed = before_cents - PayoutBatchItem.find_by(id: item.id)&.amount_cents.to_i
      if freed.positive?
        PayoutFundingCredit.create!(organization: batch.organization, amount_cents: freed, source: credit_source,
                                    note: "#{who} released from payout run ##{batch.id} — taken back")
      end
      PayoutBatchService.finalize_status!(batch.reload) if PayoutBatch.exists?(batch.id) && batch.reload.status == "partially_paid"
    end
    [ freed, 0 ].max
  end
end
