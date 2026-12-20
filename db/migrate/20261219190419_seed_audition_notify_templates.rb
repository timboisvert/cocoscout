# frozen_string_literal: true

# The messages the audition's Notify window sends (1.5.3). Reads
# content_templates, a table from long before.
class SeedAuditionNotifyTemplates < ActiveRecord::Migration[8.1]
  def up = AuditionNotify.ensure!
  def down; end
end
