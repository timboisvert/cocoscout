# frozen_string_literal: true

# A ticket can change to a ticket type that costs more (Tim, 2026-12-28: "the
# ability to upgrade someone after they've already bought a ticket"). The
# manager says how the difference is settled: no charge, or collected by the
# organization (cash, or its own card reader). What it came to, how it was
# settled, and what the organization collected are kept on the change.
class ATicketChangeCanCostMore < ActiveRecord::Migration[8.1]
  def change
    add_column :ticket_exchanges, :upgrade_cents, :integer, default: 0, null: false
    add_column :ticket_exchanges, :settled, :string
    add_column :ticket_exchanges, :collected_cents, :integer, default: 0, null: false
  end
end
