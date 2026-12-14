# frozen_string_literal: true

# Paying a payout run off the request (Tim, 2026-12-14: a run with 20 or
# more payees got a 504 from the proxy while the payments carried on).
#
# Pay now, Pay the rest from my bank, and Pay remaining each claim the run
# (start!) and hand it to PayoutRunPayJob, which calls run!. The run's page
# shows each payee being paid until the pass is done
# (Manage::PayoutBatchesController#show, #progress).
#
# What keeps anyone from being paid twice:
#   - The claim is one UPDATE that only matches a run nobody is paying and
#     that is still in the state the button was for. A second press, or a
#     second tab, matches nothing and starts nothing.
#   - A pass holds a lock on its run for as long as it's paying, so two
#     passes never pay one run at the same time.
#   - Each payee's transfer carries its own idempotency key
#     (PayoutBatchService.send_transfer!), and only payees not yet paid are
#     sent one. A pass that is cut off (a deploy stops the job) leaves its
#     claim in place; the queue runs the job again and it carries on from
#     where the run stands.
class PayoutRunPaying
  ACTIONS = %w[fund pay_rest pay_remaining].freeze

  # Not a button: the run's bank debit cleared, and everyone it was waiting
  # to pay is paid (debit_cleared!, from PayoutRunDebitClearedJob).
  DEBIT_CLEARED = "debit_cleared"

  # The run each button is for. Part of the claim, so a press that arrives
  # after the run has moved on claims nothing.
  READY = {
    "fund" => ->(runs) { runs.where(status: "draft") },
    "pay_rest" => ->(runs) { runs.where(status: "funding", funding_status: "awaiting_balance") },
    "pay_remaining" => ->(runs) { runs.where(status: PayoutBatchService::PAY_REMAINING_STATUSES, funding_status: "succeeded") }
  }.freeze

  # Namespace of the lock a pass holds on its run (pay_from_balance! has 3085).
  LOCK = 3086

  STOPPED = "Something went wrong while paying this run, and it stopped. Everyone marked Paid was paid, and nobody is paid twice."

  # Claim the run for one pass and queue the job that does it. False when
  # there was nothing to claim: someone is already paying it, or it's no
  # longer in the state this button was for.
  def self.start!(batch, action)
    raise ArgumentError, "unknown action #{action.inspect}" unless ACTIONS.include?(action)

    now = Time.current
    claimed = READY.fetch(action).call(PayoutBatch.where(id: batch.id))
                   .where("paying_seen_at IS NULL OR paying_seen_at < ?", now - PayoutBatch::PAYING_STALE_AFTER)
                   .update_all(paying_seen_at: now, paying_action: action, paying_item_id: nil, paying_error: nil, updated_at: now)
    return false unless claimed == 1

    PayoutRunPayJob.perform_later(batch.id)
    true
  end

  # The pass itself (PayoutRunPayJob). Nothing to do when the claim is gone:
  # the pass already finished, and this is the job running a second time.
  #
  # The claim is let go when the pass finishes or raises. It is not let go
  # when the job is stopped from outside (no rescue runs then), so the job's
  # next run still finds it and carries on.
  def self.run!(batch)
    return if batch.paying_seen_at.blank?

    with_run_lock(batch) do
      batch.reload
      next if batch.paying_seen_at.blank?

      begin
        pass!(batch)
        finish!(batch)
      rescue PayoutBatchService::Error => e
        # The bank couldn't be debited, or no bank is connected: the reason
        # the page gives the manager.
        finish!(batch, error: e.message)
      rescue StandardError
        settle_cut_off!(batch)
        finish!(batch, error: STOPPED)
        raise
      end
    end
  end

  # What the pass does, read from where the run stands, so a pass that was
  # cut off and runs again carries on instead of starting over.
  def self.pass!(batch)
    action = batch.paying_action
    funded = batch.funding_status == "succeeded"

    if batch.open?
      PayoutBatchService.fund!(batch, method: "ach") if action == "fund"
    elsif batch.awaiting_balance?
      # Pay now that was cut off after the balance began paying carries on
      # as the same submit; Pay the rest asks the bank for whoever is left.
      if action == "pay_rest" then PayoutBatchService.advance_from_balance!(batch, bank: true)
      elsif action == "fund" then PayoutBatchService.resume_from_balance!(batch)
      end
    elsif funded && action == "pay_remaining"
      PayoutBatchService.pay_remaining!(batch) if PayoutBatchService::PAY_REMAINING_STATUSES.include?(batch.status)
    elsif funded && %w[funded processing].include?(batch.status)
      # Funded, and cut off before everyone's transfer went: the rest of them.
      PayoutBatchService.process!(batch)
    end
  end

  # The run's bank debit cleared (the payment provider's webhook, days after
  # the run was submitted): the run is marked funded and everyone it was
  # waiting to pay is paid, here in a job, for the same reason a manager's
  # pass is. The webhook used to do it in its own request, where a run with
  # many payees outlived the provider's wait, and a server restart part way
  # left the run reading "Paying out" with no way to finish it.
  #
  # :busy when another pass is paying this run right now (the job tries
  # again shortly), else :done. Safe to run twice: a run already funded and
  # paid is left alone, and one that was cut off after funding pays whoever
  # is left. The run's page shows the payees being paid while it goes, as it
  # does for a manager's pass.
  def self.debit_cleared!(batch, funded_cents:)
    done = with_run_lock(batch) do
      batch.reload
      # A manager's pass has claimed the run and is about to start.
      next :busy if batch.paying? && batch.paying_action != DEBIT_CLEARED

      cut_off = batch.funded_at.present?
      next :done if cut_off && !(batch.funding_status == "succeeded" && %w[funded processing].include?(batch.status))

      now = Time.current
      PayoutBatch.where(id: batch.id).update_all(paying_seen_at: now, paying_action: DEBIT_CLEARED, paying_item_id: nil,
                                                 paying_error: nil, updated_at: now)
      batch.reload
      begin
        if cut_off then PayoutBatchService.process!(batch)
        else PayoutBatchService.advance_funding!(batch, "succeeded", funded_cents: funded_cents)
        end
        finish!(batch)
      rescue StandardError
        settle_cut_off!(batch)
        finish!(batch, error: STOPPED)
        raise
      end
      :done
    end
    done || :busy
  end

  def self.finish!(batch, error: nil)
    PayoutBatch.where(id: batch.id).update_all(paying_seen_at: nil, paying_item_id: nil, paying_error: error, updated_at: Time.current)
  end

  # A funded run whose pass broke part way would stay "paying" for good, with
  # no button. It reads as partly paid instead, so Pay remaining is there for
  # whoever is left. No notice goes out: nothing finished.
  def self.settle_cut_off!(batch)
    batch.reload
    return unless batch.funding_status == "succeeded" && %w[funded processing].include?(batch.status)

    batch.update_columns(status: "partially_paid", updated_at: Time.current)
  rescue StandardError => e
    Rails.logger.error("[PayoutRunPaying] run #{batch.id}: couldn't settle a cut-off pass: #{e.class} #{e.message}")
  end

  # One pass per run at a time. A second job for the same run (the queue
  # running it again while the first is still going) leaves without paying
  # anyone, and leaves the first one's claim alone.
  def self.with_run_lock(batch)
    conn = ActiveRecord::Base.connection
    return unless conn.select_value("SELECT pg_try_advisory_lock(#{LOCK}, #{batch.id.to_i})")

    begin
      yield
    ensure
      conn.select_value("SELECT pg_advisory_unlock(#{LOCK}, #{batch.id.to_i})")
    end
  end
end
