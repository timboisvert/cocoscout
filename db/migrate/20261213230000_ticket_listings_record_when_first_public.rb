# frozen_string_literal: true

# When a date's ticket page first went public (on sale or about to be,
# paused, or closed online). Canceling a show marks every date "canceled",
# a draft included, and nothing said which canceled dates had ever been
# announced, so a draft canceled with its show got a public page saying
# "This show was canceled." Nil: never public.
#
# For the dates there already: one that's public today was public from when
# it was created, as near as anything records, and so was a canceled one
# that has an order. A canceled date with no order can't be told from a
# canceled draft, so it stays nil and its page is the organization's only.
class TicketListingsRecordWhenFirstPublic < ActiveRecord::Migration[8.1]
  def up
    add_column :ticket_listings, :first_public_at, :datetime
    execute <<~SQL.squish
      UPDATE ticket_listings SET first_public_at = created_at
      WHERE status IN ('on_sale', 'paused', 'closed')
         OR (status = 'canceled' AND EXISTS (SELECT 1 FROM ticket_orders WHERE ticket_orders.ticket_listing_id = ticket_listings.id))
    SQL
  end

  def down
    remove_column :ticket_listings, :first_public_at
  end
end
