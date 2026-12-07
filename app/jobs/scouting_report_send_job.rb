# frozen_string_literal: true

# Sends an issue of The Scouting Report's queued copies, one per reader, in
# batches (ScoutingReportMailer). A copy is stamped sent, with Mailgun's
# number for it, only once Mailgun has accepted it. One that fails is tried
# again on a later pass, three passes at most with a wait between them, and
# is then left as failed with the reason. Safe to run again: it only sends
# what is still queued. Someone who stopped the report or whose address
# bounced after the send was confirmed is skipped.
#
# When every copy has gone, the issue is "sent", it appears at
# cocoscout.com/scouting-report, and each reader is notified in the app.
class ScoutingReportSendJob < ApplicationJob
  queue_as :default
  limits_concurrency to: 1, key: ->(*) { "scouting-report" }

  BATCH = 200
  PASSES = 3
  WAIT = 5.minutes

  def perform(follower_email_id, pass = 1)
    follower_email = FollowerEmail.scouting_reports.find_by(id: follower_email_id)
    return unless follower_email && follower_email.status == "sending"

    copies = follower_email.follower_email_deliveries
    copies.where(status: "queued").includes(:organization, user: :default_person).find_each(batch_size: BATCH) { |delivery| send_one(delivery) }

    failed = copies.where(status: "failed").where(sent_at: nil)
    if failed.exists? && pass < PASSES
      failed.update_all(status: "queued", updated_at: Time.current)
      self.class.set(wait: WAIT).perform_later(follower_email.id, pass + 1)
      return
    end
    return if copies.where(status: "queued").exists?

    follower_email.update!(status: "sent")
    ScoutingReportNotifyJob.perform_later(follower_email.id)
  end

  private

  def send_one(delivery)
    user = delivery.user
    if user.nil? || user.scouting_report_stopped_at.present? || EmailSuppression.suppressed?(delivery.email)
      delivery.update!(status: "skipped")
      return
    end

    message = ScoutingReportMailer.issue(delivery).deliver_now
    delivery.update!(status: "sent", sent_at: Time.current, error: nil, failed_at: nil,
                     mailgun_message_id: message&.message_id.to_s.delete("<>").presence)
  rescue StandardError => e
    Rails.logger.error("[ScoutingReportSendJob] delivery #{delivery.id}: #{e.class} #{e.message}")
    delivery.update_columns(status: "failed", failed_at: Time.current, error: e.message.to_s.first(500), updated_at: Time.current)
  end
end
