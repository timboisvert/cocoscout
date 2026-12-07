# frozen_string_literal: true

# Sends an organization's welcome email to one new follower (FollowerWelcome).
# Safe to run again: a follower is welcomed once.
class FollowerWelcomeJob < ApplicationJob
  queue_as :default

  def perform(follower_id)
    follower = Follower.find_by(id: follower_id)
    FollowerWelcome.deliver(follower) if follower
  end
end
