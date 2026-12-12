# frozen_string_literal: true

# Which kinds of event sell tickets is a box office setting first (Tim,
# 2026-12-12): every organization starts with Shows only, a production can
# override it, and one date can answer for itself.
#
#   ticketing_profiles.ticketed_event_types   the box office's event types
#   production_ticketings.event_matching      nil now means "the box office's
#                                             event types"; "event_types" (its
#                                             own) and "manual" stay
#   shows.tickets_mode                         a date's own answer; "cocoscout"
#                                             (sold here though its kind
#                                             isn't) joins "elsewhere" and
#                                             "none"
#
# Nothing that sells today stops selling:
#   - "All performances" sold shows, classes, and workshops. A production on
#     it with a class or workshop coming up keeps those three as its own
#     event types; every other one now uses the box office's (Shows).
#   - "By event type" with only Show ticked, or nothing ticked and nothing of
#     those kinds coming, is the box office's choice already.
#   - Dates kept out with "Not this one" (production_ticketings.
#     excluded_show_ids) now say so themselves: no tickets.
#
# Plain SQL, so it reads nothing app code would.
class TicketedEventTypes < ActiveRecord::Migration[8.1]
  def up
    add_column :ticketing_profiles, :ticketed_event_types, :jsonb, default: [ "show" ], null: false

    change_column_null :production_ticketings, :event_matching, true
    change_column_default :production_ticketings, :event_matching, from: "all", to: nil

    keeps_classes = <<~SQL.squish
      EXISTS (
        SELECT 1 FROM shows
        WHERE shows.production_id = production_ticketings.production_id
          AND shows.canceled = FALSE
          AND shows.date_and_time > NOW()
          AND shows.event_type IN ('class', 'workshop')
      )
    SQL
    performances = '["show", "class", "workshop"]'

    execute <<~SQL.squish
      UPDATE production_ticketings
      SET event_matching = 'event_types', event_type_filter = '#{performances}'::jsonb
      WHERE (event_matching = 'all' OR (event_matching = 'event_types' AND event_type_filter = '[]'::jsonb))
        AND #{keeps_classes}
    SQL
    execute <<~SQL.squish
      UPDATE production_ticketings
      SET event_matching = NULL, event_type_filter = '[]'::jsonb
      WHERE event_matching = 'all'
         OR (event_matching = 'event_types' AND event_type_filter IN ('[]'::jsonb, '["show"]'::jsonb))
    SQL

    execute <<~SQL.squish
      UPDATE shows
      SET tickets_mode = 'none'
      WHERE tickets_mode IS NULL
        AND id IN (
          SELECT (jsonb_array_elements_text(excluded_show_ids))::bigint
          FROM production_ticketings
          WHERE excluded_show_ids <> '[]'::jsonb
        )
    SQL
  end

  def down
    execute "UPDATE production_ticketings SET event_matching = 'all' WHERE event_matching IS NULL"
    change_column_default :production_ticketings, :event_matching, from: nil, to: "all"
    change_column_null :production_ticketings, :event_matching, false
    remove_column :ticketing_profiles, :ticketed_event_types
  end
end
