# frozen_string_literal: true

# Sends an issue of The Scouting Report (newsletters plan, step 5): a test
# to the superadmins first, then one copy per reader
# (ScoutingReportAudience), now or at a set time. ScoutingReportSendJob
# sends the copies in batches.
#
# Two things must be true before an issue goes to anyone: a test of the
# words as they are now was sent, and CocoScout's own mailing address is
# set (every copy carries it at its foot).
#
# An issue uses none of any organization's emails and isn't counted against
# the month's limit on emails to followers
# (FollowerEmailAllowance.platform_used), so sending one can never stop an
# organization's own newsletter. Every copy is still counted in what
# CocoScout sends (MailVolume).
class ScoutingReportSender
  class Error < StandardError; end

  SCHEDULE_AHEAD = 90.days
  TEST_ADDRESSES = 5

  # The people a test goes to unless others are named: CocoScout's own.
  def self.superadmin_addresses
    User.where(email_address: User::SUPERADMIN_EMAILS).order(:id).pluck(:email_address)
  end

  # A test of the draft as it is now, written as one organization's owner
  # would get it when one is chosen. Sending it is what lets the issue go.
  def self.test!(follower_email, addresses:, organization: nil, note: nil)
    raise Error, "This issue was already sent." unless follower_email.draft?
    raise Error, "Add a subject first." if follower_email.subject.blank?
    raise Error, "Write something first." unless follower_email.written?

    addresses = Array(addresses).map { |address| address.to_s.strip }.compact_blank.uniq
    raise Error, "Enter an address to send the test to." if addresses.empty?
    bad = addresses.reject { |address| address.match?(URI::MailTo::EMAIL_REGEXP) }
    raise Error, "#{bad.to_sentence} #{bad.one? ? "isn't an email address" : "aren't email addresses"}." if bad.any?
    raise Error, "A test goes to #{TEST_ADDRESSES} addresses at most." if addresses.size > TEST_ADDRESSES

    addresses.each { |address| ScoutingReportMailer.test_email(follower_email, to: address, organization: organization, note: note).deliver_later }
    stamp = follower_email.targets.merge("tested_digest" => ScoutingReport.draft_digest(follower_email), "tested_at" => Time.current.iso8601,
                                         "tested_to" => addresses)
    follower_email.update_columns(targets: stamp)
    addresses
  end

  # What stops an issue from going, in the order to fix it; nil when it can.
  def self.blocker(follower_email)
    return "Add a subject first." if follower_email.subject.blank?
    return "Write something first." unless follower_email.written?
    return "Enter CocoScout's mailing address first. Every copy carries it at its foot." unless ScoutingReport.postal_address
    return "Send a test of the issue as it is now first. It has changed since the last test." if follower_email.targets["tested_digest"].present? && !ScoutingReport.tested?(follower_email)
    return "Send a test first. A test goes to the superadmins before an issue goes to anyone." unless ScoutingReport.tested?(follower_email)

    nil
  end

  # `at`: a time to send it instead of now. Every check is made now, and the
  # issue waits as "scheduled"; FollowerEmailScheduleJob sends it when its
  # time comes (`scheduled: true`), to whoever its audience is then.
  def self.send!(follower_email, user, at: nil, scheduled: false)
    raise Error, "Sending to followers isn't switched on yet." unless FollowerEmailSender.switched_on?
    raise Error, "This issue was already sent." unless follower_email.draft? || (scheduled && follower_email.scheduled?)

    stopped_by = blocker(follower_email)
    raise Error, stopped_by if stopped_by
    raise Error, "Pick a time that hasn't passed yet." if at && at <= Time.current
    raise Error, "Pick a time within the next 90 days." if at && at > SCHEDULE_AHEAD.from_now

    readers = ScoutingReportAudience.new(follower_email).readers
    raise Error, "Nobody matches those choices. Change who it goes to." if readers.empty?

    if at
      follower_email.update!(status: "scheduled", scheduled_at: at, scheduled_by: user, sent_back_at: nil, sent_back_note: nil)
      return follower_email
    end

    now = Time.current
    follower_email.with_lock do
      raise Error, "This issue was already sent." unless follower_email.draft? || (scheduled && follower_email.scheduled?)

      rows = readers.map do |reader|
        { follower_email_id: follower_email.id, user_id: reader.user.id, organization_id: reader.organization.id,
          email: reader.user.email_address.to_s.strip.downcase, status: "queued", created_at: now, updated_at: now }
      end
      rows.each_slice(1000) { |slice| FollowerEmailDelivery.insert_all(slice, unique_by: :index_follower_email_deliveries_one_per_user) }
      follower_email.update!(status: "sending", sent_at: now, sent_by: user, recipient_count: rows.size, sent_back_at: nil, sent_back_note: nil)
    end
    ScoutingReportSendJob.perform_later(follower_email.id)
    follower_email
  end

  # A scheduled issue's time has come. If it can't go (its words changed
  # after the test, nobody matches now), it goes back to drafts with the
  # reason, which its page on Superadmin shows.
  def self.send_scheduled!(follower_email)
    return unless follower_email.scheduled?

    send!(follower_email, follower_email.scheduled_by || follower_email.created_by, scheduled: true)
  rescue Error => e
    follower_email.update!(status: "draft", scheduled_at: nil, sent_back_at: Time.current, sent_back_note: e.message)
    nil
  end

  def self.unschedule!(follower_email)
    follower_email.update!(status: "draft", scheduled_at: nil, scheduled_by: nil) if follower_email.scheduled?
  end
end
