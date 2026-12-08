# frozen_string_literal: true

# The words growing a list needs (newsletters plan, step 8): the sign-up
# page's two emails and two page states (FollowerSignup), the line at an
# email's foot for someone who joined there, and the notification when a
# spreadsheet has finished adding people (FollowerUpload). Rendering a
# missing key raises, so they are seeded here.
class SeedNewsletterGrowthTemplates < ActiveRecord::Migration[8.1]
  KEYS = %w[follower_signup_confirm follower_signup_already follower_signup_sent follower_signup_done
            follower_email_footer_signup follower_upload_done].freeze

  def up
    FollowerTemplates.ensure!(keys: KEYS)
  end

  def down
    ContentTemplate.where(key: KEYS).delete_all
  end
end
