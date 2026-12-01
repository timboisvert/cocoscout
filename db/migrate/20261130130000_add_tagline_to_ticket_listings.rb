# frozen_string_literal: true

# A date's own tagline: the one line under its name, beside the title and
# description a date can already have of its own (Tim, 2026-11-30: "We have
# descriptions on shows. So we should have tag lines on shows as well"). An
# organization's own website reads it with the date's description and poster.
class AddTaglineToTicketListings < ActiveRecord::Migration[8.1]
  def change
    add_column :ticket_listings, :tagline, :string
  end
end
