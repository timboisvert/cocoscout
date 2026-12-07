# frozen_string_literal: true

# The words Newsletters on every plan adds (step 3; Tim, 2026-12-06):
# why a follower gets an email, by how they joined; the guards'
# notifications to an organization's owner and managers; and the
# superadmins' notices. Rendering a missing key raises, so they are seeded
# here. Two that exist change their words and are written over: the
# milestone on a contractor's list (it ends with what an email costs) and
# the superadmins' notice of a pack bought (it says how it was paid).
class SeedNewslettersOnEveryPlanTemplates < ActiveRecord::Migration[8.1]
  FOLLOWER_KEYS = %w[follower_email_footer_checkout follower_email_footer_shared follower_email_footer_course
                     follower_email_footer_page follower_email_footer_added
                     newsletter_let_through_sent newsletter_let_through newsletter_sent_back
                     newsletter_sending_paused newsletter_sending_resumed].freeze
  SUPERADMIN_KEYS = %w[superadmin_newsletter_waiting superadmin_newsletters_paused superadmin_follower_limit_close].freeze

  def up
    FollowerTemplates.ensure!(keys: FOLLOWER_KEYS)
    FollowerTemplates.ensure!(keys: %w[mailing_list_milestone], overwrite: true)
    SuperadminTemplates.ensure!(keys: SUPERADMIN_KEYS)
    SuperadminTemplates.ensure!(keys: %w[superadmin_follower_email_block_bought], overwrite: true)
  end

  def down
    ContentTemplate.where(key: FOLLOWER_KEYS + SUPERADMIN_KEYS).delete_all
  end
end
