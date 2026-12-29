# frozen_string_literal: true

# A ticket that was moved to another date or changed to another ticket type
# is replaced by a new ticket with a new code. The old code keeps working:
# it scans as the ticket that replaced it (Tim, 2026-12-28), so a buyer
# holding the first email is never turned away. Each replaced ticket now
# names its replacement.
#
# Moves made before today are paired here: a move's old tickets and the new
# order's tickets were written in the same order, so the first old one is
# the first new one. A move whose counts differ is left alone.
class AReplacedTicketKnowsItsReplacement < ActiveRecord::Migration[8.1]
  class Exchange < ActiveRecord::Base
    self.table_name = "ticket_exchanges"
  end

  class OldTicket < ActiveRecord::Base
    self.table_name = "tickets"
  end

  def up
    add_column :tickets, :replaced_by_id, :bigint
    add_index :tickets, :replaced_by_id, where: "replaced_by_id IS NOT NULL"
    OldTicket.reset_column_information

    Exchange.find_each do |exchange|
      old_ids = Array(exchange.ticket_ids).map(&:to_i)
      new_ids = OldTicket.where(ticket_order_id: exchange.to_order_id).order(:id).pluck(:id)
      next if old_ids.empty? || old_ids.size != new_ids.size

      old_ids.zip(new_ids).each { |old_id, new_id| OldTicket.where(id: old_id, status: "exchanged", replaced_by_id: nil).update_all(replaced_by_id: new_id) }
    end

    # Both emails said "The old ones no longer work."
    TicketingTemplates.ensure!(keys: %w[ticket_order_moved ticket_order_retyped], overwrite: true)
  end

  def down
    remove_column :tickets, :replaced_by_id
  end
end
