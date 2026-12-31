# frozen_string_literal: true

# The confirmation a performer gets when their audition request arrives
# (AuditionRequestNotificationJob). Audition settings said one was sent, and
# none was (Tim, 2026-12-31: "Send one"). Reads content_templates, a table
# from long before; ensure! adds only the templates that are missing.
class SeedAuditionRequestReceivedTemplate < ActiveRecord::Migration[8.1]
  def up = AuditionNotify.ensure!
  def down; end
end
