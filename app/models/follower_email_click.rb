# frozen_string_literal: true

# One click on one link in one copy of a newsletter (FollowerEmailTracking).
class FollowerEmailClick < ApplicationRecord
  belongs_to :follower_email_delivery
  belongs_to :follower_email_link
end
