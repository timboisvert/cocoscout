# frozen_string_literal: true

# Sends the newsletters whose set time has come (newsletters plan, step 6).
# Runs every minute; each email is sent once, by FollowerEmailSender.
class FollowerEmailScheduleJob < ApplicationJob
  queue_as :default

  def perform
    FollowerEmail.where(status: "scheduled").where(scheduled_at: ..Time.current).order(:scheduled_at).find_each do |email|
      # CocoScout's own newsletter has its own sender: no organization, no allowance.
      next ScoutingReportSender.send_scheduled!(email) if email.scouting_report?

      FollowerEmailSender.send_scheduled!(email)
    rescue StandardError => e
      raise if Rails.env.test?

      Rails.logger.error("[FollowerEmailScheduleJob] email #{email.id}: #{e.class}: #{e.message}")
    end
  end
end
