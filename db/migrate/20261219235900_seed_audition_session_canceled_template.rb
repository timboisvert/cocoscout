# frozen_string_literal: true

# The team's notification when someone cancels the audition session they
# chose (1.5.3). Rendering a missing key raises, so it's seeded here.
class SeedAuditionSessionCanceledTemplate < ActiveRecord::Migration[8.1]
  def up
    PlatformTemplates.ensure!(keys: %w[audition_session_canceled])
  end

  def down
    ContentTemplate.where(key: "audition_session_canceled").delete_all
  end
end
