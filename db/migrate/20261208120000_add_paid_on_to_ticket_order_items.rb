# frozen_string_literal: true

# A product added to an order from a show's page (TicketProductAdds): paid
# for outside the order, in cash at the door or on another site (a bottle
# bought with Ticket Tailor tickets). paid_on is nil for a line bought with
# its order, "cash", or "elsewhere" with the site in ticket_source_id.
class AddPaidOnToTicketOrderItems < ActiveRecord::Migration[8.1]
  def change
    add_column :ticket_order_items, :paid_on, :string
    add_reference :ticket_order_items, :ticket_source, foreign_key: true, null: true
    add_reference :ticket_order_items, :added_by, foreign_key: { to_table: :users }, null: true
  end
end
