# frozen_string_literal: true

# A date's own tagline and description live on the show itself, where its
# name already is (Tim, 2026-12-01: "Yes, on the show"), not on its ticket
# listing: every date can have its own, on the box office or not, and its
# Settings → Basic Information is where they are set, as a production's are.
#
# What dates already have moves with them. ticket_listings.tagline stays for
# one release, unread (TicketListing ignores it), so the code running during
# the deploy isn't reading a column that has gone; a later migration drops
# it. Plain SQL: no app code runs here.
class MoveADatesWordsOntoTheShow < ActiveRecord::Migration[8.1]
  def up
    add_column :shows, :tagline, :string

    execute <<~SQL.squish
      UPDATE shows SET tagline = left(btrim(ticket_listings.tagline), 150)
      FROM ticket_listings
      WHERE ticket_listings.show_id = shows.id AND btrim(COALESCE(ticket_listings.tagline, '')) <> ''
    SQL

    # The description is rich text: its row changes whose it is.
    execute <<~SQL.squish
      UPDATE action_text_rich_texts
      SET record_type = 'Show', record_id = ticket_listings.show_id
      FROM ticket_listings
      WHERE action_text_rich_texts.record_type = 'TicketListing' AND action_text_rich_texts.name = 'description'
        AND action_text_rich_texts.record_id = ticket_listings.id
        AND NOT EXISTS (SELECT 1 FROM action_text_rich_texts mine
                        WHERE mine.record_type = 'Show' AND mine.name = 'description' AND mine.record_id = ticket_listings.show_id)
    SQL
  end

  def down
    execute <<~SQL.squish
      UPDATE action_text_rich_texts
      SET record_type = 'TicketListing', record_id = ticket_listings.id
      FROM ticket_listings
      WHERE action_text_rich_texts.record_type = 'Show' AND action_text_rich_texts.name = 'description'
        AND action_text_rich_texts.record_id = ticket_listings.show_id
    SQL
    execute <<~SQL.squish
      UPDATE ticket_listings SET tagline = shows.tagline FROM shows
      WHERE ticket_listings.show_id = shows.id AND shows.tagline IS NOT NULL
    SQL
    remove_column :shows, :tagline
  end
end
