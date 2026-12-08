# frozen_string_literal: true

# How many emails to followers an organization can still send: its email
# credits. One credit sends one email to one person.
#
# Newsletters is on every plan, and the plan changes only the price (its
# step 3; Tim, 2026-12-06):
#   - Pro includes 500 a month (Tim, 2026-10-23), used first and gone at the
#     end of the month;
#   - the Producer plan includes its first 250, once (Tim, 2026-12-06);
#   - beyond those, an organization buys packs of 1,000 (FollowerEmailBlock):
#     $5 on Pro, on its monthly bill, and $10 on the Producer plan, by card.
#     What a pack paid for never expires and stays the organization's on any
#     plan. A send that needs more than is left offers the packs it takes.
class FollowerEmailAllowance
  INCLUDED_PER_MONTH = 500
  INCLUDED_TO_START = 250

  def initialize(organization, month: Date.current)
    @organization = organization
    @month = month
  end

  # On the Pro terms: 500 a month. Every paid plan, and an organization
  # CocoScout has given Pro.
  def monthly? = @organization.on_paid_plan?

  def included = monthly? ? INCLUDED_PER_MONTH : INCLUDED_TO_START

  # Every email it sent this month, from the included ones and from packs.
  def sent
    @sent ||= deliveries.where(sent_at: range).count
  end

  # This month's emails that came out of paid packs.
  def paid_used_this_month
    @paid_used_this_month ||= @organization.follower_emails.where(sent_at: range).sum(:paid_emails_used)
  end

  # Of the included emails, how many are used: this month's on Pro; on the
  # Producer plan, every one it ever sent that no pack paid for, so the 250
  # are counted once and an organization that leaves Pro has had its start.
  def used
    spent = if monthly?
      sent - paid_used_this_month
    else
      # Counted the moment an email is sent, so two sends in a row can't both use the 250.
      @organization.follower_emails.where.not(sent_at: nil).sum(:recipient_count) - @organization.follower_emails.sum(:paid_emails_used)
    end
    [ [ spent, 0 ].max, included ].min
  end

  def free_left = [ included - used, 0 ].max

  # Paid emails not used yet, from every pack it bought and kept.
  def paid_left
    @paid_left ||= [ @organization.follower_email_blocks.kept.sum(:emails) - @organization.follower_emails.sum(:paid_emails_used), 0 ].max
  end

  def left = free_left + paid_left
  def percent_used = [ (used * 100.0 / included).round, 100 ].min
  def allows?(count) = count <= left
  def resets_on = @month.next_month.beginning_of_month

  # How many packs a send of this size would need on top of what's left.
  def blocks_needed(count)
    allows?(count) ? 0 : ((count - left) / FollowerEmailBlock::EMAILS.to_f).ceil
  end

  # Of a send this size, how many emails come out of paid packs: the
  # included ones go first.
  def paid_part(count) = [ count - free_left, 0 ].max

  # What 1,000 emails cost this organization, and how a pack is paid for.
  def price_cents = FollowerEmailBlock.price_cents_for(@organization)
  def by_card? = FollowerEmailBlock.by_card?(@organization)

  # What a send of this size costs the organization: its paid part at the
  # price of the packs it comes from. Included emails cost nothing.
  def cost_cents(count)
    EmailCost.cents_for(@organization, paid_part(count))
  end

  # What an organization has, to finish "you have ...": "310 email credits
  # left this month and 70 more that you bought" on Pro; one number on the
  # Producer plan, "858 email credits".
  def left_words
    credits = ->(number) { "#{ActiveSupport::NumberHelper.number_to_delimited(number)} #{number == 1 ? 'email credit' : 'email credits'}" }
    return credits.(left) unless monthly?

    free = "#{credits.(free_left)} left this month"
    paid_left.positive? ? "#{free} and #{ActiveSupport::NumberHelper.number_to_delimited(paid_left)} more that you purchased" : free
  end

  # All of CocoScout's emails to followers this month, every organization,
  # queued ones too. FOLLOWERS_MONTHLY_CAP sets the limit, under the sending
  # plan's own; 2,000 unless set.
  PLATFORM_CAP_DEFAULT = 2_000
  # Superadmins are notified once a month's sending passes this share of it.
  PLATFORM_WARN_AT = 0.8

  def self.platform_cap
    ENV["FOLLOWERS_MONTHLY_CAP"].presence&.to_i || PLATFORM_CAP_DEFAULT
  end

  def self.platform_used(month: Date.current)
    # Copies to followers only. The Scouting Report's copies go to users
    # (user_id), and an issue of it must never stop an organization's send.
    FollowerEmailDelivery.where(user_id: nil).where(created_at: month.beginning_of_month.beginning_of_day..month.end_of_month.end_of_day).count
  end

  def self.platform_allows?(count, month: Date.current)
    platform_used(month: month) + count <= platform_cap
  end

  private

  def deliveries
    FollowerEmailDelivery.joins(:follower_email).where(follower_emails: { organization_id: @organization.id })
  end

  def range = @month.beginning_of_month.beginning_of_day..@month.end_of_month.end_of_day
end
