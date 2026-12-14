# frozen_string_literal: true

# A performer's page now lists credits and training in the order the editor
# shows them, the order they can drag. Until now the page ignored that order
# and sorted each list newest first, so a drag changed nothing a visitor saw.
#
# So that nobody's page changes on the day this ships: a list nobody ever
# dragged (its order is still the order it was typed in) is put in the order
# the page showed it, newest first. A list that was dragged is left alone;
# its page now shows the order its owner chose. No rows are added or removed.
class CreditsKeepTheOrderTheirPageShows < ActiveRecord::Migration[8.1]
  def up
    execute <<~SQL.squish
      WITH ranked AS (
        SELECT id, performance_section_id AS list,
               row_number() OVER (PARTITION BY performance_section_id ORDER BY position, id) AS by_position,
               row_number() OVER (PARTITION BY performance_section_id ORDER BY created_at, id) AS by_made,
               row_number() OVER (PARTITION BY performance_section_id ORDER BY year_start DESC, created_at DESC, id DESC) AS by_page
        FROM performance_credits
        WHERE performance_section_id IS NOT NULL
      ), undragged AS (
        SELECT list FROM ranked GROUP BY list HAVING bool_and(by_position = by_made)
      )
      UPDATE performance_credits
      SET position = ranked.by_page - 1
      FROM ranked
      WHERE ranked.id = performance_credits.id
        AND ranked.list IN (SELECT list FROM undragged)
        AND performance_credits.position <> ranked.by_page - 1
    SQL

    execute <<~SQL.squish
      WITH ranked AS (
        SELECT id, person_id AS list,
               row_number() OVER (PARTITION BY person_id ORDER BY position, id) AS by_position,
               row_number() OVER (PARTITION BY person_id ORDER BY created_at, id) AS by_made,
               row_number() OVER (PARTITION BY person_id ORDER BY year_start DESC, created_at DESC, id DESC) AS by_page
        FROM training_credits
      ), undragged AS (
        SELECT list FROM ranked GROUP BY list HAVING bool_and(by_position = by_made)
      )
      UPDATE training_credits
      SET position = ranked.by_page - 1
      FROM ranked
      WHERE ranked.id = training_credits.id
        AND ranked.list IN (SELECT list FROM undragged)
        AND training_credits.position <> ranked.by_page - 1
    SQL
  end

  def down
    # The order a list was typed in is not kept anywhere else; nothing to undo.
  end
end
