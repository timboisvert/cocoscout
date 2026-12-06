# frozen_string_literal: true

# The people on a contract always see how its tickets are selling (Tim,
# 2026-12-06: "we're just giving them their ticket sales always now ...
# Don't allow us to not enable that on a contract"). The switch is gone from
# the contract's Tickets step, from amending a contract, and from a show's
# and a production's Visibility page, so a contract that had it off could
# never be switched back on: every contract shares from here.
#
# The column stays, always true, for the code that still reads it.
class ContractsAlwaysShareTicketSales < ActiveRecord::Migration[8.1]
  def up
    changed = execute("UPDATE contracts SET shares_ticket_sales = TRUE WHERE shares_ticket_sales = FALSE").cmd_tuples
    say "#{changed} #{changed == 1 ? 'contract' : 'contracts'} had ticket sales switched off and now #{changed == 1 ? 'shares' : 'share'} them."
  end

  def down
    # Which contracts had it off is not kept.
  end
end
