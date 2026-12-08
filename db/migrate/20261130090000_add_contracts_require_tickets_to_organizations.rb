# frozen_string_literal: true

# Contract Settings → Ticketing: whether a contract that includes CocoScout
# Ticketing has to carry at least one ticket tier before its Tickets step
# continues (Tim, 2026-11-30). On to start, so nothing goes on sale half set
# up; an organization that writes the contract first and enters its tickets
# later in Ticketing turns it off.
class AddContractsRequireTicketsToOrganizations < ActiveRecord::Migration[8.1]
  def change
    add_column :organizations, :contracts_require_tickets, :boolean, default: true, null: false
  end
end
