# frozen_string_literal: true

# Pays a payout run a manager submitted (PayoutRunPaying), off the request,
# so a run with many payees never times out and the run's page shows each
# payee being paid as it happens. Safe to run twice: a pass that already
# finished has let go of its claim, and one that was cut off carries on.
class PayoutRunPayJob < ApplicationJob
  queue_as :default

  def perform(batch_id)
    batch = PayoutBatch.find_by(id: batch_id)
    return unless batch

    # Paydays and bank days are the organization's own.
    TimeZones.use(batch.organization.time_zone.presence || TimeZones.default) do
      PayoutRunPaying.run!(batch)
    end
  end
end
