# frozen_string_literal: true

# A payout run is paid in a job (PayoutRunPayJob), not in the request: a run
# with 20 or more payees took longer than the proxy waits, and the manager
# got a 504 while the payments carried on (2026-12-14). These say that a run
# is being paid right now, so the page shows each payee as they're paid and
# a second press of the button does nothing (PayoutRunPaying).
#
#   paying_seen_at  the last sign of life from the pass: when it was
#                   claimed, then as each payee is paid. Nil: nobody is
#                   paying this run right now.
#   paying_action   what the manager pressed: fund, pay_rest, or
#                   pay_remaining. Kept after the pass, for what it says
#                   when it finishes.
#   paying_item_id  the payee being paid this moment.
#   paying_error    why the last pass stopped, if it did.
class PayoutRunsArePaidInAJob < ActiveRecord::Migration[8.1]
  def change
    add_column :payout_batches, :paying_seen_at, :datetime
    add_column :payout_batches, :paying_action, :string
    add_column :payout_batches, :paying_item_id, :bigint
    add_column :payout_batches, :paying_error, :string
  end
end
