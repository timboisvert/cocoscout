# frozen_string_literal: true

# A payout run's bank debit cleared (StripeWebhooksController, days after the
# run was submitted): mark the run funded and pay everyone it was waiting to
# pay (PayoutRunPaying.debit_cleared!). In a job, so the webhook answers at
# once however many payees the run has, and a job that is stopped part way
# is run again by the queue and pays only who is left.
class PayoutRunDebitClearedJob < ApplicationJob
  queue_as :default

  # Trouble before the run is marked funded (the database, say) is tried
  # again: the provider has already been told its webhook arrived. Once the
  # run is funded, a second try finds it so and pays nobody twice.
  retry_on StandardError, wait: 1.minute, attempts: 3

  # Another pass is paying the run this moment (a manager's, just finishing):
  # look again in half a minute, for up to ten minutes.
  BUSY_WAIT = 30.seconds
  BUSY_TRIES = 20

  def perform(batch_id, funded_cents, tries = 0)
    batch = PayoutBatch.find_by(id: batch_id)
    return unless batch

    result = TimeZones.use(batch.organization.time_zone.presence || TimeZones.default) do
      PayoutRunPaying.debit_cleared!(batch, funded_cents: funded_cents)
    end
    return unless result == :busy && tries < BUSY_TRIES

    self.class.set(wait: BUSY_WAIT).perform_later(batch_id, funded_cents, tries + 1)
  end
end
