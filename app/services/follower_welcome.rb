# frozen_string_literal: true

# The welcome email (newsletters plan, step 8): one email an organization
# writes once, in the composer, that goes by itself to each new follower.
#
# Who gets it: someone who joined a list BY THEMSELVES and was on none of
# the organization's lists before. That is the box at checkout, the Follow
# box on the ticket page, a list's sign-up page or the form on the
# organization's website, and a course's sign-up page. Never someone added
# by hand, pasted, uploaded, taken from Contacts, added through the API, or
# shared from another organization: they didn't ask the organization for
# anything just now.
#
# When it goes: only while the switch is on (organizations.welcome_email_on),
# the email has a subject and something in it, the organization has said
# where replies go and its mailing address (FollowerEmailSender.details?),
# its sending isn't paused (NewsletterGuards), and it has an email left.
# Each one uses one email of the allowance, the included ones first. It
# never buys a pack: with none left it just doesn't go.
#
# Once per follower, for good (followers.welcome_sent_at), whatever the
# switch does later.
#
# How it is counted: the one FollowerEmail (kind "welcome") stays a draft, so
# it can always be changed and is never in the lists of sent emails. Each
# copy is a FollowerEmailDelivery, so opens and clicks count as on any
# email. The allowance reads the email's own numbers: recipient_count goes
# up by one for each copy, paid_emails_used by one when the copy came from a
# pack, and sent_at is the time of its FIRST copy and never moves.
class FollowerWelcome
  class << self
    # The organization's welcome email, made empty the first time its page
    # is opened.
    def email_for(organization, created_by: nil)
      existing(organization) || organization.follower_emails.create!(kind: "welcome", status: "draft", created_by: created_by,
                                                                    subject: "Welcome to #{organization.name}")
    end

    def existing(organization)
      organization.follower_emails.where(kind: "welcome").order(:id).first
    end

    def written?(email) = email.present? && email.subject.to_s.strip.present? && email.written?

    # Whether a new follower would be sent it right now, and when not, the
    # first thing in the way: :off, :unwritten, :details, :paused, or :none_left.
    def state(organization, email = existing(organization))
      return :off unless organization.welcome_email_on?
      return :unwritten unless written?(email)
      return :details unless FollowerEmailSender.details?(organization)
      return :paused if NewsletterGuards.paused?(organization)
      return :none_left unless FollowerEmailAllowance.new(organization).left.positive?

      :sending
    end

    # Puts a follower on lists (the block does it), and welcomes them when
    # they were on none of the organization's lists before and are on one
    # now. Only the places where someone joins by themselves call this.
    def joining(follower)
      new_here = follower && follower.welcome_sent_at.nil? && !follower.mailing_list_memberships.exists?
      result = yield
      deliver_later(follower) if new_here && follower.mailing_list_memberships.exists?
      result
    end

    def deliver_later(follower)
      return unless follower&.persisted? && follower.welcome_sent_at.nil?
      return unless follower.organization.welcome_email_on?

      FollowerWelcomeJob.perform_later(follower.id)
    end

    # Sends it, once. Answers what happened: :sent, or why not.
    def deliver(follower)
      organization = follower.organization
      email = existing(organization)
      blocked = state(organization, email)
      return blocked unless blocked == :sending

      delivery = nil
      outcome = email.with_lock do
        follower.reload
        next :sent_before if follower.welcome_sent_at
        next :not_following unless follower.emailable? && follower.mailing_list_memberships.exists?

        allowance = FollowerEmailAllowance.new(organization)
        next :none_left unless allowance.left.positive? && FollowerEmailAllowance.platform_allows?(1)

        now = Time.current
        delivery = email.follower_email_deliveries.create!(follower: follower, email: follower.email, status: "queued")
        FollowerEmail.where(id: email.id).update_all([
          "recipient_count = recipient_count + 1, paid_emails_used = paid_emails_used + ?, sent_at = COALESCE(sent_at, ?)",
          allowance.free_left.zero? ? 1 : 0, now
        ])
        follower.update_column(:welcome_sent_at, now)
        :sent
      end
      return outcome unless outcome == :sent

      send_copy(delivery, follower)
      :sent
    rescue ActiveRecord::RecordNotUnique
      :sent_before
    end

    private

    def send_copy(delivery, follower)
      message = FollowerMailer.follower_email(delivery).deliver_now
      delivery.update!(status: "sent", sent_at: Time.current, mailgun_message_id: message&.message_id.to_s.delete("<>").presence)
      follower.update_column(:last_emailed_at, Time.current)
    rescue StandardError => e
      Rails.logger.error("[FollowerWelcome] delivery #{delivery.id}: #{e.class} #{e.message}")
      delivery.update_columns(status: "failed", failed_at: Time.current, error: e.message.to_s.first(500), updated_at: Time.current)
    end
  end
end
