# frozen_string_literal: true

# Notifications to CocoScout's superadmins (User#superadmin?, the people in
# User::SUPERADMIN_EMAILS) about the business (Tim, 2026-11-14: "I get no
# notification when someone signs up for Pro"): an organization made, and an
# organization starting to pay for Pro. The Notifications list and a push to
# their phones, never an email; the words are SuperadminTemplates. Nobody is
# shown as the sender: the push says CocoScout. A tap opens the organization
# in Superadmin. A notice that can't be sent is logged and never fails what
# it is about.
class SuperadminNotices
  CATEGORY = "platform"

  class << self
    # Organization#after_create_commit.
    def organization_created(organization)
      owner = organization.owner
      deliver(
        kind: "organization_created", template_key: "superadmin_organization_created", subject: organization,
        variables: { organization_name: organization.name,
                     owner_name: (owner&.person&.name.presence || owner&.email_address.presence || "Someone"),
                     organization_url: urls.organization_detail_url(organization, **url_options) },
        path: urls.organization_detail_path(organization)
      )
    end

    # A lead answered a sales email (Sales::Reader): their rep hears, and
    # nobody else. With no rep's account, every superadmin.
    def sales_reply(email)
      lead = email.lead
      contact = lead.lead_contacts.find_by(email: email.from_email)
      deliver(
        kind: "sales_reply", template_key: "superadmin_sales_reply", subject: lead, to: [ email.sales_rep&.user ].compact.presence,
        variables: { sender: contact&.name.presence || email.from_name.presence || "Someone", lead_name: lead.name, excerpt: email.body.to_s.squish.truncate(200),
                     lead_url: urls.superadmin_sales_lead_url(lead, **url_options) },
        path: urls.superadmin_sales_lead_path(lead)
      )
    end

    # Emails to people they know, to get the sales inbox ready before the
    # first sales emails, and the week's sales emails (Sales::Reminders; Tim,
    # 2026-12-16: "I need you reminding her and me"): the rep and every
    # superadmin, once a day at most.
    def sales_reminder(rep, kind:, variables:)
      about = rep || SalesProgram.in_order.first
      return if Notification.where(category: CATEGORY, kind: kind, subject: about, created_at: Time.current.all_day).exists?

      deliver(kind: kind, template_key: "superadmin_#{kind}", subject: about, to: [ *recipients, rep&.user ].compact.uniq,
              variables: variables.merge(sales_url: urls.superadmin_sales_url(**url_options)), path: urls.superadmin_sales_path)
    end

    # An organization that wasn't paying for Pro now is, once per upgrade:
    # via: :subscription (a Pro subscription of its own; SubscriptionSyncService)
    # or :monthly_bill (Organization#start_pro_on_monthly_bill!). A renewal, a
    # repeat sync, or a trial turning into a paid plan is not one.
    #
    # Webhooks can arrive out of order (a late "incomplete" between two
    # "active"s), so a second start within a day of the last one is the same
    # upgrade and tells nobody again.
    def pro_started(organization, via:)
      return if Notification.where(category: CATEGORY, kind: "pro_started", subject: organization).where(created_at: 1.day.ago..).exists?

      deliver(
        kind: "pro_started", template_key: "superadmin_pro_started", subject: organization,
        variables: { organization_name: organization.name, plan: plan_words(organization, via),
                     finances_url: urls.finances_org_detail_url(org_id: organization.id, **url_options) },
        path: urls.finances_org_detail_path(org_id: organization.id)
      )
    end

    # An organization bought a block of extra emails to followers
    # (FollowerEmailBlock#after_create_commit).
    def follower_email_block_bought(block)
      organization = block.organization
      deliver(
        kind: "follower_email_block_bought", template_key: "superadmin_follower_email_block_bought", subject: organization,
        variables: { organization_name: organization.name, emails: ActiveSupport::NumberHelper.number_to_delimited(block.emails),
                     price: ActiveSupport::NumberHelper.number_to_currency(block.price_cents / 100.0, precision: 0),
                     how: (block.card? ? "It was paid by card." : "It goes on their next bill."),
                     email_url: urls.finances_email_url(**url_options) },
        path: urls.finances_email_path
      )
    end

    # An organization's first email to a large list it added by hand is
    # waiting for a look before it sends (NewsletterGuards.hold!).
    def newsletter_waiting(follower_email)
      organization = follower_email.organization
      deliver(
        kind: "newsletter_waiting", template_key: "superadmin_newsletter_waiting", subject: follower_email,
        variables: { organization_name: organization.name, subject: follower_email.subject.to_s,
                     count: ActiveSupport::NumberHelper.number_to_delimited(follower_email.audience.recipient_count),
                     waiting_url: urls.newsletters_waiting_url(**url_options) },
        path: urls.newsletters_waiting_path
      )
    end

    # Each morning while an email still waits (NewsletterWaitingReminderJob;
    # Tim, 2026-12-07: "how do I know to go look?"): one notice for all of
    # them, once a day.
    def newsletters_still_waiting(now: Time.current)
      zone = ActiveSupport::TimeZone["America/Chicago"]
      today = now.in_time_zone(zone).beginning_of_day
      waiting = FollowerEmail.waiting_for_a_look.where(held_at: ...today).includes(:organization).to_a
      return if waiting.empty?
      return if Notification.where(category: CATEGORY, kind: "newsletter_still_waiting", created_at: today..).exists?

      oldest = waiting.first
      number = ->(n) { ActiveSupport::NumberHelper.number_to_delimited(n) }
      what = if waiting.one?
        "#{oldest.organization.name}'s email to #{number.call(oldest.audience.recipient_count)} people is"
      else
        "#{number.call(waiting.size)} newsletters are"
      end
      deliver(
        kind: "newsletter_still_waiting", template_key: "superadmin_newsletter_still_waiting", subject: oldest,
        variables: { what: what, since: oldest.held_at.in_time_zone(zone).strftime("%A, %B %-d"),
                     waiting_url: urls.newsletters_waiting_url(**url_options) },
        path: urls.newsletters_waiting_path
      )
    end

    # Sending paused for an organization: bounces or spam reports passed the
    # line (NewsletterGuards.pause!).
    def newsletters_paused(organization, reason)
      deliver(
        kind: "newsletters_paused", template_key: "superadmin_newsletters_paused", subject: organization,
        variables: { organization_name: organization.name, reason: reason.to_s.sub("your last email", "its last email"),
                     waiting_url: urls.newsletters_waiting_url(**url_options) },
        path: urls.newsletters_waiting_path
      )
    end

    # The month's mail is close to what the Mailgun plan includes: once a
    # month (MailVolume.check!).
    def mail_volume_close(volume)
      mail_volume_notice(volume, "mail_volume_close", "superadmin_mail_volume_close")
    end

    # At the month's pace it's time to move up a Mailgun plan: once a month.
    def mail_upgrade_near(volume)
      mail_volume_notice(volume, "mail_upgrade_near", "superadmin_mail_upgrade_near")
    end

    # Email to followers, every organization together, has passed 80% of the
    # month's limit, where sending stops: once a month
    # (FollowerEmailSender, after each send).
    def follower_limit_close
      volume = MailVolume.new
      record = volume.record or return
      return if volume.follower_sent < volume.follower_cap * FollowerEmailAllowance::PLATFORM_WARN_AT
      return if Notification.where(category: CATEGORY, kind: "follower_limit_close", subject: record).exists?

      number = ->(n) { ActiveSupport::NumberHelper.number_to_delimited(n) }
      deliver(
        kind: "follower_limit_close", template_key: "superadmin_follower_limit_close", subject: record,
        variables: { sent: number.call(volume.follower_sent), limit: number.call(volume.follower_cap),
                     month: volume.month.strftime("%B"), email_url: urls.finances_email_url(**url_options) },
        path: urls.finances_email_path
      )
    end

    # Two venues, or two rooms of one, that might be the same place
    # (VenueLookalikesJob): one notice for what was just found.
    def lookalikes_found(pairs)
      pairs = Array(pairs).select { |pair| pair.first && pair.second }
      return if pairs.empty?

      pair = pairs.first
      names = "#{pair.first.name} and #{pair.second.name}"
      what = if pairs.many? then "#{pairs.size} pairs of venues or rooms might be the same"
      elsif pair.room? then "2 rooms at #{pair.first.venue.name} might be the same room: #{names}"
      else "2 venues might be the same: #{names}"
      end
      deliver(
        kind: "venues_look_alike", template_key: "superadmin_venues_look_alike", subject: pair,
        variables: { what: what, venues_url: urls.superadmin_venues_url(**url_options) }, path: urls.superadmin_venues_path
      )
    end

    # Someone says a shared venue's name or address is wrong (VenueCorrection).
    def venue_correction_requested(correction)
      deliver(
        kind: "venue_correction", template_key: "superadmin_venue_correction", subject: correction,
        variables: { venue_name: correction.venue.name, sender: correction.sender.presence || "Someone", note: correction.note.truncate(140),
                     venue_url: urls.superadmin_venue_url(correction.venue, **url_options) },
        path: urls.superadmin_venue_path(correction.venue)
      )
    end

    def recipients = User.where(email_address: User::SUPERADMIN_EMAILS).select(&:superadmin?)

    private

    def deliver(kind:, template_key:, variables:, path:, subject:, to: nil)
      (to || recipients).each do |user|
        Notifier.deliver(user: user, category: CATEGORY, kind: kind, template_key: template_key,
                         variables: variables, path: path, subject: subject)
      end
    rescue StandardError => e
      Rails.logger.error("[SuperadminNotices] #{kind} for organization #{subject&.id} not sent: #{e.class}: #{e.message}")
      Sentry.capture_exception(e) if defined?(Sentry)
    end

    def mail_volume_notice(volume, kind, template_key)
      record = volume.record or return
      return if Notification.where(category: CATEGORY, kind: kind, subject: record).exists?

      number = ->(n) { ActiveSupport::NumberHelper.number_to_delimited(n) }
      deliver(
        kind: kind, template_key: template_key, subject: record,
        variables: { sent: number.call(volume.sent), plan: number.call(volume.plan_emails), percent: volume.percent.to_s,
                     projected: number.call(volume.projected.to_i), upgrade_at: number.call(volume.upgrade_at),
                     month: volume.month.strftime("%B"), email_url: urls.finances_email_url(**url_options) },
        path: urls.finances_email_path
      )
    end

    def plan_words(organization, via)
      return "Pro on the monthly bill" if via.to_sym == :monthly_bill

      plan = organization.subscription_interval == "year" ? "Pro, yearly" : "Pro, monthly"
      first_payment = organization.subscription_current_period_end
      # Stripe's "trial" is the rest of a comp: a paid plan that starts when it ends.
      return plan unless organization.subscription_status == "trialing" && first_payment

      "#{plan}, with the first payment due #{first_payment.strftime('%b %-d')}"
    end

    def urls = Rails.application.routes.url_helpers
    def url_options = Rails.application.config.action_mailer.default_url_options || { host: "localhost", port: 3000 }
  end
end
