# frozen_string_literal: true

# Sends an email to followers: one FollowerEmailDelivery per person it goes
# to (FollowerAudience), then FollowerEmailSendJob sends them. A send the
# manager confirmed goes to exactly who the send window counted.
class FollowerEmailSender
  class Error < StandardError; end

  # How far ahead an email can be set to send.
  SCHEDULE_AHEAD = 90.days

  def self.switched_on?
    return true unless Rails.env.production?

    ENV["FOLLOWERS_MAIL_DOMAIN"].present? || ENV["FOLLOWERS_SENDING"] == "on"
  end

  # Whether the organization has what every newsletter must carry: a working
  # address for replies, and the mailing address the law requires. The send
  # window requests both once ("Before your first email").
  def self.details?(organization)
    organization.newsletter_reply_address.present? && organization.email_postal_address.present?
  end

  # `buy_blocks`: how many packs of emails the sender agreed to buy for this
  # send (FollowerEmailBlock). It must be exactly what the send needs, as
  # the send window showed it: nobody is charged for a number they didn't
  # see. On Pro they go on the next monthly bill. On the Producer plan the
  # kept card is charged first (EmailPackPurchase.charge!; `purchase_token`
  # is the window's, so pressing twice charges once), and if the payment
  # fails nothing is sent.
  #
  # `at`: a time to send it instead of now (newsletters plan, step 6). Every
  # check is made now, nothing is used or charged, and the email waits as
  # "scheduled" with the packs the sender agreed to; FollowerEmailScheduleJob
  # sends it when its time comes (`scheduled: true`), to whoever its
  # audience is then.
  def self.send!(follower_email, user, buy_blocks: 0, purchase_token: nil, at: nil, scheduled: false)
    # In production only once it's switched on: its own sending domain
    # (FOLLOWERS_MAIL_DOMAIN, release checklist §2b), or, while we try it out,
    # cocoscout.com's own domain under a CocoScout-wide monthly cap
    # (FOLLOWERS_SENDING=on; Tim, 2026-10-28).
    raise Error, "Sending to followers isn't switched on yet." unless switched_on?
    raise Error, "This email was already sent." unless follower_email.draft? || (scheduled && follower_email.scheduled?)
    raise Error, "Add a subject first." if follower_email.subject.blank?
    raise Error, "Write something first." unless follower_email.written?
    # Started from a template with a spot for words written each time.
    raise Error, "Write your words in the marked spot first." if NewsletterTemplateFill.empty_spot?(follower_email)
    raise Error, "Pick a time that hasn't passed yet." if at && at <= Time.current
    raise Error, "Pick a time within the next 90 days." if at && at > SCHEDULE_AHEAD.from_now

    organization = follower_email.organization
    raise Error, "Sending is paused for #{organization.name}. CocoScout is looking, and will write to you." if NewsletterGuards.paused?(organization)
    raise Error, "This email is waiting for CocoScout to look at it." if NewsletterGuards.waiting?(follower_email)
    raise Error, "Add where replies go and your mailing address first, in Newsletters settings." unless details?(organization)

    recipients = follower_email.audience.recipients
    raise Error, "Nobody on those lists can be emailed." unless recipients.exists?

    allowance = FollowerEmailAllowance.new(organization)
    count = recipients.count
    unless FollowerEmailAllowance.platform_allows?(count)
      raise Error, "CocoScout has sent all the emails to followers it can this month. Sending opens again on " \
                   "#{allowance.resets_on.strftime('%b %-d')}, or pick a smaller list or segment."
    end
    needed = allowance.blocks_needed(count)
    by_card = needed.positive? && allowance.by_card?
    if needed.positive? && buy_blocks.to_i != needed
      more = ActiveSupport::NumberHelper.number_to_delimited(needed * FollowerEmailBlock::EMAILS)
      price = ActiveSupport::NumberHelper.number_to_currency(needed * allowance.price_cents / 100.0, precision: 0)
      raise Error, "This email would use #{ActiveSupport::NumberHelper.number_to_delimited(count)} email credits, and you have #{allowance.left_words}. " \
                   "Purchase #{more} more for #{price}, or pick a smaller list or segment."
    end
    # A first big send to people added by hand waits for a look. Nothing is
    # used or charged until it sends (NewsletterGuards.let_send!).
    if NewsletterGuards.waits?(follower_email, recipients)
      follower_email.update!(scheduled_at: at, scheduled_by: user) if at
      return NewsletterGuards.hold!(follower_email, user, buy_blocks: needed)
    end
    if at
      follower_email.update!(status: "scheduled", scheduled_at: at, scheduled_by: user, held_buy_blocks: needed)
      return follower_email
    end

    paid = allowance.paid_part(count)
    if by_card
      begin
        EmailPackPurchase.charge!(organization, packs: needed, by: user, token: purchase_token, follower_email: follower_email)
      rescue EmailPackPurchase::Error => e
        raise Error, "#{e.message} The email wasn't sent."
      end
    end

    now = Time.current
    follower_email.with_lock do
      raise Error, "This email was already sent." unless follower_email.draft? || (scheduled && follower_email.scheduled?)

      rows = recipients.pluck(:id, :email).map do |id, email|
        { follower_email_id: follower_email.id, follower_id: id, email: email, status: "queued", created_at: now, updated_at: now }
      end
      rows.each_slice(1000) { |slice| FollowerEmailDelivery.insert_all(slice, unique_by: :index_follower_email_deliveries_unique) }
      EmailPackPurchase.add_to_bill!(organization, packs: needed, by: user, follower_email: follower_email) if needed.positive? && !by_card
      follower_email.update!(status: "sending", sent_at: now, sent_by: user, recipient_count: rows.size, paid_emails_used: paid)
    end
    FollowerEmailSendJob.perform_later(follower_email.id)
    SuperadminNotices.follower_limit_close
    follower_email
  end

  # A scheduled email's time has come. It sends as the sender agreed: with
  # no more packs than they saw. If it can't (the list grew past the emails
  # left, a payment failed, sending was paused), it goes back to drafts and
  # the organization's managers are notified why.
  def self.send_scheduled!(follower_email)
    return unless follower_email.scheduled?

    organization = follower_email.organization
    sender = follower_email.scheduled_by || follower_email.created_by
    count = follower_email.audience.recipient_count
    needed = FollowerEmailAllowance.new(organization).blocks_needed(count)
    if needed > follower_email.held_buy_blocks
      raise Error, "It would now go to #{ActiveSupport::NumberHelper.number_to_delimited(count)} people, which takes more email credits than you agreed to purchase when you scheduled it."
    end

    send!(follower_email, sender, buy_blocks: needed, purchase_token: "scheduled-#{follower_email.id}", scheduled: true)
    NewsletterGuards.notify_scheduled(follower_email, "newsletter_scheduled_sent",
                                      count: ActionController::Base.helpers.pluralize(ActiveSupport::NumberHelper.number_to_delimited(follower_email.recipient_count), "person"))
    follower_email
  rescue Error => e
    follower_email.update!(status: "draft", scheduled_at: nil, held_buy_blocks: 0)
    NewsletterGuards.notify_scheduled(follower_email, "newsletter_scheduled_missed", reason: e.message)
    nil
  end

  # The sender changes their mind before it starts.
  def self.unschedule!(follower_email)
    follower_email.update!(status: "draft", scheduled_at: nil, scheduled_by: nil, held_buy_blocks: 0) if follower_email.scheduled?
  end
end
