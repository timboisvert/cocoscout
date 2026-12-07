# frozen_string_literal: true

# The balance of emails an organization can send is called email credits
# (the Newsletters redesign; Tim, 2026-12-07). Four seeded templates said
# "emails" for it: the three notifications to an organization when an email
# didn't send, was sent back, or its sending was paused, and the
# superadmins' notice of a purchase. Their words are changed in place, so
# anything else a superadmin wrote into them stays.
class EmailCreditsInNewsletterTemplates < ActiveRecord::Migration[8.1]
  class Template < ActiveRecord::Base
    self.table_name = "content_templates"
  end

  WORDS = {
    "newsletter_scheduled_missed" => [ [ "no emails were used", "no email credits were used" ] ],
    "newsletter_sent_back" => [ [ "no emails were used", "no email credits were used" ] ],
    "newsletter_sending_paused" => [ [ "Your followers and your emails are untouched", "Your followers, your emails, and your email credits are untouched" ] ],
    "superadmin_follower_email_block_bought" => [ [ "{{emails}} emails for Newsletters", "{{emails}} email credits for Newsletters" ],
                                                  [ "Extra follower emails bought", "Email credits bought" ] ]
  }.freeze

  def up
    reword { |text, from, to| text.gsub(from, to) }
  end

  def down
    reword { |text, from, to| text.gsub(to, from) }
  end

  private

  def reword
    WORDS.each do |key, pairs|
      template = Template.find_by(key: key)
      next unless template

      changed = %w[name subject body message_body].each_with_object({}) do |column, found|
        now = template[column]
        next if now.blank?

        after = pairs.reduce(now) { |text, (from, to)| yield(text, from, to) }
        found[column] = after unless after == now
      end
      template.update_columns(changed.merge(updated_at: Time.current)) if changed.any?
    end
  end
end
