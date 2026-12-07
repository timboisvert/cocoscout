# frozen_string_literal: true

# What keeps CocoScout's sending address clean now that every organization
# can send (Newsletters, step 3; Tim, 2026-12-06). People who ticked a box at
# a checkout, a sign-up page, or a ticket page requested the emails; a list
# typed or pasted in is the risk, since one bad list can get every
# organization's newsletters marked as spam.
#
#   1. Adding people by hand requires a statement that they requested the
#      emails (the list's own Add people window).
#   2. An organization's first send to more than 200 people it added by hand
#      waits for CocoScout to look (hold!), and a superadmin lets it send
#      (let_send!) or sends it back with a note (send_back!). Once one has
#      been let through, the organization's later emails don't wait.
#   3. Sending pauses for an organization when a send's bounces pass 5% or
#      its spam reports pass 0.3%, counted once the send reached 100 people
#      (check_rates!). Superadmins are notified, and one of them switches
#      sending back on (resume!).
#
# An organization whose followers all joined at a checkout, a sign-up page,
# or a ticket page never meets the second guard.
class NewsletterGuards
  CATEGORY = "followers"
  # Sources where the person chose to follow.
  CHOSE_KINDS = %w[checkout shared page course signup].freeze
  HAND_ADDED_LIMIT = 200
  BOUNCE_LIMIT = 0.05
  SPAM_LIMIT = 0.003
  COUNTED_FROM = 100

  class << self
    def paused?(organization) = organization.newsletters_paused_at.present?

    # The recipients nobody but the organization put on a list.
    def hand_added(recipients)
      recipients.where.not(id: FollowerSource.where(kind: CHOSE_KINDS).select(:follower_id))
    end

    # Whether this email waits for a look before it sends.
    def waits?(follower_email, recipients = follower_email.audience.recipients)
      return false if follower_email.cleared_at.present?
      return false if follower_email.organization.follower_emails.where.not(cleared_at: nil).exists?

      hand_added(recipients).count > HAND_ADDED_LIMIT
    end

    def waiting?(follower_email) = follower_email.draft? && follower_email.held_at.present?

    # The sender pressed send, and the email waits. Nothing is used or paid
    # until it sends. `buy_blocks` is what the send window showed and the
    # sender agreed to, for when it does.
    def hold!(follower_email, user, buy_blocks: 0)
      follower_email.update!(held_at: Time.current, held_by: user, held_buy_blocks: buy_blocks.to_i, sent_back_at: nil, sent_back_note: nil)
      SuperadminNotices.newsletter_waiting(follower_email)
      follower_email
    end

    # The organization takes it back to edit.
    def take_back!(follower_email)
      follower_email.update!(held_at: nil, held_by: nil, held_buy_blocks: 0)
    end

    # A superadmin looked, and it can go. It sends at once as the sender
    # agreed; if it can't (the emails left changed, or a payment failed), it
    # goes back to drafts cleared, and the organization is notified why.
    def let_send!(follower_email, by:)
      sender = follower_email.held_by || follower_email.created_by
      packs = follower_email.held_buy_blocks
      follower_email.update!(cleared_at: Time.current, cleared_by: by, held_at: nil)
      begin
        # One that was set for a later time keeps it.
        at = follower_email.scheduled_at&.future? ? follower_email.scheduled_at : nil
        FollowerEmailSender.send!(follower_email, sender, buy_blocks: packs, purchase_token: "let-send-#{follower_email.id}", at: at)
        if at
          notify_managers(follower_email, "newsletter_let_through_scheduled", time: at.in_time_zone(follower_email.organization.time_zone.presence || "America/Chicago").strftime("%A, %B %-d at %-l:%M %p"))
          return :scheduled
        end
        notify_managers(follower_email, "newsletter_let_through_sent",
                        count: ActionController::Base.helpers.pluralize(ActiveSupport::NumberHelper.number_to_delimited(follower_email.recipient_count), "person"))
        :sent
      rescue FollowerEmailSender::Error => e
        notify_managers(follower_email, "newsletter_let_through", reason: e.message)
        :ready
      end
    end

    # A superadmin sends it back to the organization's drafts with a note.
    def send_back!(follower_email, by:, note:)
      follower_email.update!(held_at: nil, held_buy_blocks: 0, sent_back_at: Time.current, sent_back_note: note.to_s.strip.presence)
      notify_managers(follower_email, "newsletter_sent_back", note: note.to_s.strip.presence || "Write to us at info@cocoscout.com and we will explain.")
      follower_email
    end

    # After a bounce or a spam report arrives for one of an email's copies:
    # past either line, the organization's sending pauses.
    def check_rates!(follower_email)
      organization = follower_email.organization
      total = follower_email.recipient_count.to_i
      return false if total < COUNTED_FROM || paused?(organization)

      counts = follower_email.follower_email_deliveries.where(status: %w[bounced complained]).group(:status).count
      bounced = counts["bounced"].to_i
      complained = counts["complained"].to_i
      reason = if bounced > total * BOUNCE_LIMIT
        "#{delimited(bounced)} of the #{delimited(total)} addresses in your last email bounced. That is more than 5 in 100, which is the point where mail providers start to block a sender."
      elsif complained > total * SPAM_LIMIT
        "#{delimited(complained)} of the #{delimited(total)} people your last email went to marked it as spam. That is more than 3 in 1,000, which is the point where mail providers start to block a sender."
      end
      return false unless reason

      pause!(organization, reason, follower_email: follower_email)
      true
    end

    def pause!(organization, reason, follower_email: nil)
      organization.update!(newsletters_paused_at: Time.current, newsletters_paused_reason: reason)
      SuperadminNotices.newsletters_paused(organization, reason)
      managers(organization).each do |user|
        deliver(user, "newsletter_sending_paused", { organization_name: organization.name, reason: reason },
                organization: organization, subject: follower_email || organization, path: urls.manage_mailing_lists_path)
      end
    end

    def resume!(organization, by: nil)
      return unless paused?(organization)

      organization.update!(newsletters_paused_at: nil, newsletters_paused_reason: nil)
      managers(organization).each do |user|
        deliver(user, "newsletter_sending_resumed", { organization_name: organization.name },
                organization: organization, subject: organization, path: urls.manage_mailing_lists_path)
      end
    end

    # What became of a scheduled email, to the organization's managers.
    def notify_scheduled(follower_email, key, extra)
      notify_managers(follower_email, key, extra)
    end

    private

    def managers(organization)
      ([ organization.owner ] + User.where(id: organization.organization_roles.where(company_role: "manager").select(:user_id)).to_a).compact.uniq
    end

    def notify_managers(follower_email, key, extra)
      organization = follower_email.organization
      path = follower_email.draft? ? urls.manage_edit_follower_email_path(follower_email) : urls.manage_follower_email_path(follower_email)
      managers(organization).each do |user|
        deliver(user, key, { organization_name: organization.name, subject: follower_email.subject.to_s }.merge(extra),
                organization: organization, subject: follower_email, path: path)
      end
    end

    def deliver(user, key, variables, organization:, subject:, path:)
      Notifier.deliver(user: user, category: CATEGORY, kind: key, template_key: key, variables: variables,
                       path: path, organization: organization, subject: subject)
    rescue StandardError => e
      raise if Rails.env.test?

      Rails.logger.error("[NewsletterGuards] #{key} to user #{user&.id}: #{e.class}: #{e.message}")
      nil
    end

    def delimited(number) = ActiveSupport::NumberHelper.number_to_delimited(number)
    def urls = Rails.application.routes.url_helpers
  end
end
