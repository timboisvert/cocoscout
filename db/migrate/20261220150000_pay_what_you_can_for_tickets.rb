# frozen_string_literal: true

# Pay what you can for tickets (1.5.3; Tim, 2026-12-19). The box office
# allows it (off for every organization) and holds the amounts buyers choose
# from; a production or a date may use amounts of its own. A date priced
# Pay what you can sells one ticket type marked pay_what_you_can, whose
# price_cents is the minimum (0: any amount). Switching ways puts the other
# way's types away rather than deleting them. An order remembers the amount
# chosen for each ticket and whether the buyer covered the fees.
class PayWhatYouCanForTickets < ActiveRecord::Migration[8.1]
  def change
    change_table :ticketing_profiles, bulk: true do |t|
      t.boolean :pwyc_enabled, default: false, null: false
      t.integer :pwyc_amounts, array: true, default: [ 1000, 2000, 3000 ], null: false
      t.boolean :pwyc_another_amount, default: true, null: false
    end
    change_table :production_ticketings, bulk: true do |t|
      t.integer :pwyc_amounts, array: true
      t.boolean :pwyc_another_amount
    end
    change_table :ticket_listings, bulk: true do |t|
      t.integer :pwyc_amounts, array: true
      t.boolean :pwyc_another_amount
    end
    change_table :ticket_tiers, bulk: true do |t|
      t.string :pricing, default: "fixed", null: false
      t.boolean :put_away, default: false, null: false
    end
    change_table :ticket_orders, bulk: true do |t|
      t.integer :pwyc_amount_cents
      t.boolean :pwyc_cover_fees
    end
  end
end
