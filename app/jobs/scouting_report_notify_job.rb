# frozen_string_literal: true

# An issue of The Scouting Report is out: each reader whose copy went gets a
# notification in the app that opens the issue's page. Once per issue
# (`targets["notified_at"]`), so running it again notifies nobody twice.
class ScoutingReportNotifyJob < ApplicationJob
  queue_as :default

  KIND = "scouting_report_out"

  def perform(follower_email_id)
    follower_email = FollowerEmail.scouting_reports.find_by(id: follower_email_id)
    return unless follower_email&.sent?

    claimed = FollowerEmail.where(id: follower_email.id).where("NOT jsonb_exists(targets, 'notified_at')")
                           .update_all([ "targets = targets || jsonb_build_object('notified_at', ?::text)", Time.current.iso8601 ])
    return if claimed.zero?

    path = ScoutingReport.issue_path(follower_email)
    follower_email.follower_email_deliveries.went.where.not(user_id: nil).includes(:user, :organization).find_each do |delivery|
      next unless delivery.user

      Notifier.deliver(user: delivery.user, category: ScoutingReport::CATEGORY, kind: KIND, template_key: "scouting_report_out",
                       variables: { subject: follower_email.subject.to_s }, path: path, organization: delivery.organization)
    rescue StandardError => e
      raise if Rails.env.test?

      Rails.logger.error("[ScoutingReportNotifyJob] delivery #{delivery.id}: #{e.class}: #{e.message}")
    end
  end
end
