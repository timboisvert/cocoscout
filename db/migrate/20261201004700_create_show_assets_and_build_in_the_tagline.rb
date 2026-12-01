# frozen_string_literal: true

# A show's own items from its organization's list of visual assets (Tim,
# 2026-12-01: "Can't I show there that I can override a description at the
# show level? Or a tagline at the show level? or the eventbrite image at the
# show level?"). A row here is one date's own file or words for an item; with
# none, the date uses its production's. The Poster and the Wide image stay
# where the app reads them (the show's attachments), and their row only
# remembers who added them and when; the Show description and the Tagline
# stay on the date's ticket listing and have no row.
#
# The Tagline becomes a built-in item, like the Show description (Tim, the
# same day: "One tagline"). An organization that already made a written item
# named "Tagline" keeps it as the built-in one, and what its productions wrote
# there becomes the production's tagline where the production has none. Plain
# SQL: no app code runs here.
class CreateShowAssetsAndBuildInTheTagline < ActiveRecord::Migration[8.1]
  def up
    create_table :show_assets do |t|
      t.references :show, null: false, foreign_key: true, index: false
      t.references :asset_spec, null: false, foreign_key: true
      t.text :text_value
      t.integer :width
      t.integer :height
      t.references :uploaded_by_user, foreign_key: { to_table: :users }
      t.string :uploaded_by_name
      t.string :last_change
      t.datetime :changed_at
      t.timestamps
      t.index %i[show_id asset_spec_id], unique: true, name: "index_show_assets_one_per_spec"
    end

    execute <<~SQL.squish
      UPDATE asset_specs
      SET builtin = 'tagline', max_length = LEAST(COALESCE(max_length, 150), 150)
      WHERE id IN (
        SELECT MIN(id) FROM asset_specs
        WHERE builtin IS NULL AND kind = 'text' AND archived_at IS NULL AND lower(btrim(name)) = 'tagline'
        GROUP BY organization_id
      )
    SQL

    execute <<~SQL.squish
      UPDATE productions
      SET tagline = left(regexp_replace(btrim(production_assets.text_value), '\\s+', ' ', 'g'), 150)
      FROM production_assets
      JOIN asset_specs ON asset_specs.id = production_assets.asset_spec_id
      WHERE production_assets.production_id = productions.id
        AND asset_specs.builtin = 'tagline'
        AND (productions.tagline IS NULL OR productions.tagline = '')
        AND btrim(COALESCE(production_assets.text_value, '')) <> ''
    SQL
  end

  def down
    execute "UPDATE asset_specs SET builtin = NULL WHERE builtin = 'tagline'"
    drop_table :show_assets
  end
end
