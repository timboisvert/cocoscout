# frozen_string_literal: true

# A video on a profile is a link. When one is pasted we ask its site for the
# video's name, picture, and length (VideoLinkDetails), and whether it can
# play on another site's page; this is where the answer is kept. Every column
# is empty for the videos already here, and they show as they do today until
# their site has been asked.
#
# Instagram and TikTok get a kind of their own, since both now play in the
# page. The four stored links to them were "other" (3).
class ProfileVideosKeepWhatTheirSiteSays < ActiveRecord::Migration[8.1]
  def up
    add_column :profile_videos, :found_title, :string, limit: 200
    add_column :profile_videos, :poster_url, :string, limit: 500
    add_column :profile_videos, :duration_seconds, :integer
    add_column :profile_videos, :plays_here, :boolean
    add_column :profile_videos, :details_checked_at, :datetime

    execute "UPDATE profile_videos SET video_type = 4 WHERE video_type = 3 AND url ~* '^https?://([a-z0-9-]+\\.)*instagram\\.com/'"
    execute "UPDATE profile_videos SET video_type = 5 WHERE video_type = 3 AND url ~* '^https?://([a-z0-9-]+\\.)*tiktok\\.com/'"
  end

  def down
    execute "UPDATE profile_videos SET video_type = 3 WHERE video_type IN (4, 5)"
    remove_column :profile_videos, :details_checked_at
    remove_column :profile_videos, :plays_here
    remove_column :profile_videos, :duration_seconds
    remove_column :profile_videos, :poster_url
    remove_column :profile_videos, :found_title
  end
end
