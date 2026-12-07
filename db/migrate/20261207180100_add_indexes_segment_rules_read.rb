# frozen_string_literal: true

# What a segment's rules read (SegmentQuery), on lists of tens of thousands:
# a follower's purchases by kind and time, who started following when, each
# follower's latest emails, and which copies of an email were opened or
# clicked.
class AddIndexesSegmentRulesRead < ActiveRecord::Migration[8.1]
  disable_ddl_transaction!

  def change
    add_index :follower_sources, %i[follower_id kind occurred_at], name: "index_follower_sources_on_follower_kind_and_time",
              algorithm: :concurrently, if_not_exists: true
    add_index :followers, %i[organization_id created_at], name: "index_followers_on_organization_id_and_created_at",
              algorithm: :concurrently, if_not_exists: true
    add_index :follower_email_deliveries, %i[follower_id sent_at], name: "index_follower_email_deliveries_on_follower_and_sent_at",
              algorithm: :concurrently, if_not_exists: true
    add_index :follower_email_deliveries, %i[follower_email_id opened_at], name: "index_follower_email_deliveries_opened",
              where: "opened_at IS NOT NULL", algorithm: :concurrently, if_not_exists: true
    add_index :follower_email_deliveries, %i[follower_email_id clicked_at], name: "index_follower_email_deliveries_clicked",
              where: "clicked_at IS NOT NULL", algorithm: :concurrently, if_not_exists: true
  end
end
