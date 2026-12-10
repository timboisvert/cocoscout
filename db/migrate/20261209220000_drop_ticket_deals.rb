# frozen_string_literal: true

# Deals ("another show for less, offered at checkout") were version one of
# that idea and went unused (Tim, 2026-12-09: "get rid of Deals... We'll
# eventually go a different direction"). A ticket that was sold on a deal
# keeps the price it was sold for; only the note of which deal goes.
class DropTicketDeals < ActiveRecord::Migration[8.0]
  def up
    remove_foreign_key :tickets, :ticket_offers, if_exists: true
    remove_reference :tickets, :ticket_offer, index: true, if_exists: true
    remove_foreign_key :ticket_purchases, column: :earned_by_purchase_id, if_exists: true
    remove_reference :ticket_purchases, :earned_by_purchase, index: true, if_exists: true
    drop_table :ticket_offers, if_exists: true
  end

  def down
    raise ActiveRecord::IrreversibleMigration
  end
end
