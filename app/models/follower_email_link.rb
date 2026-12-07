# frozen_string_literal: true

# One link a sent newsletter carries, so its clicks can be counted by link
# (FollowerEmailTracking).
class FollowerEmailLink < ApplicationRecord
  belongs_to :follower_email
  has_many :follower_email_clicks, dependent: :delete_all

  validates :url, presence: true, format: { with: %r{\Ahttps?://\S+\z}i }
end
