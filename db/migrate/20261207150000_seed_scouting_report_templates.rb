# frozen_string_literal: true

# The words around The Scouting Report (newsletters plan, step 5): why a
# reader got it, the note on a test, the notification that an issue is out,
# and the page that stops it (ScoutingReportTemplates). Rendering a missing
# key raises, so they are seeded here. Data only: no tables or columns.
class SeedScoutingReportTemplates < ActiveRecord::Migration[8.1]
  def up
    ScoutingReportTemplates.ensure!
  end

  def down
    ContentTemplate.where(key: ScoutingReportTemplates::KEYS).delete_all
  end
end
