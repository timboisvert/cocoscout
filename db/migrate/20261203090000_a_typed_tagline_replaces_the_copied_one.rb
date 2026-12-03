# frozen_string_literal: true

# Before the Tagline was built in, a producer typed their tagline into the
# organization's own "Tagline" written item. Building it in copied those
# words onto the production only where the production had no tagline. But
# Stars & Garters had already copied its website's taglines onto its
# productions on 2026-11-30, so there the producer's own line was skipped and
# the website kept showing the old one (Tim, 2026-12-02, on Pavlov Improv:
# its page "isn't using their tagline that they uploaded"; "do both").
#
# What a producer typed is the tagline: it replaces the production's wherever
# the two differ. The words stay on the item's row, as they did when the
# Tagline was built in. Each change is listed in the migration's output.
# Plain SQL: no app code runs here, so no production.changed goes out and a
# website that follows these shows the new lines on its next build.
class ATypedTaglineReplacesTheCopiedOne < ActiveRecord::Migration[8.1]
  TYPED = "left(regexp_replace(btrim(production_assets.text_value), '\\s+', ' ', 'g'), 150)"
  WHERE = <<~SQL.squish
    production_assets.production_id = productions.id
    AND asset_specs.builtin = 'tagline'
    AND btrim(COALESCE(production_assets.text_value, '')) <> ''
    AND productions.tagline IS DISTINCT FROM #{TYPED}
  SQL

  def up
    rows = select_rows(<<~SQL.squish)
      SELECT productions.id, productions.name, productions.tagline, #{TYPED}
      FROM productions, production_assets
      JOIN asset_specs ON asset_specs.id = production_assets.asset_spec_id
      WHERE #{WHERE}
      ORDER BY productions.id
    SQL
    rows.each { |id, name, was, typed| say "#{name} (#{id}): #{was.inspect} becomes #{typed.inspect}", true }

    execute <<~SQL.squish
      UPDATE productions
      SET tagline = #{TYPED}, updated_at = CURRENT_TIMESTAMP
      FROM production_assets
      JOIN asset_specs ON asset_specs.id = production_assets.asset_spec_id
      WHERE #{WHERE}
    SQL
  end

  # The line each production had before isn't kept anywhere.
  def down; end
end
