# frozen_string_literal: true

# Everything that added or used an organization's email credits, newest
# first, for the Email credits page (the Newsletters redesign; Tim,
# 2026-12-07): each email it sent, each month's welcome emails, each
# purchase, and each purchase CocoScout gave back.
#
# What each line can say truthfully, from what the app keeps:
#
#   - a sent email: how many email credits it used, and how many of those
#     were included with the plan and how many were bought
#     (recipient_count and paid_emails_used, written when it was sent);
#   - welcome emails: how many went in a month (one FollowerEmailDelivery
#     each). Which of them used a bought credit is kept only as one total,
#     not copy by copy;
#   - a purchase and a refund: the email credits and the day.
#
# The balance after each line (`bought_after`) is of BOUGHT email credits
# only. Included ones can't be put in a running balance: they arrive and
# run out by the plan the organization was on that month, and no record is
# kept of the plan it was on in the past. So a line never carries a total
# that would have to guess at it.
#
# `bought_after` is nil where even the bought balance isn't certain: between
# the first and the last welcome email, when any welcome email used a
# bought credit (the total is known, the day of each is not).
class EmailCreditsHistory
  Line = Struct.new(:kind, :at, :change, :included, :bought, :bought_after, :email, :block, :month, keyword_init: true) do
    def sent? = kind == :sent
    def welcome? = kind == :welcome
    def purchase? = kind == :bought
    def refund? = kind == :refunded
    def used? = sent? || welcome?
  end

  SHOWS = %w[sent bought].freeze
  MONTHS = 4

  def initialize(organization, now: Time.current)
    @organization = organization
    @now = now
  end

  # Whether a balance of bought email credits is worth a column: only for
  # an organization that ever bought any.
  def bought_any? = blocks.any?

  # Newest first. `show`: "sent" for what used email credits, "bought" for
  # what added them (and refunds), anything else for everything.
  def lines(show = nil)
    all = built.reverse
    case show.to_s
    when "sent" then all.select(&:used?)
    when "bought" then all.reject(&:used?)
    else all
    end
  end

  # Email credits used in each of the last four months, oldest first:
  # [{ month: Date, count: n }]. The last is this month so far.
  def months
    first = @now.to_date.beginning_of_month << (MONTHS - 1)
    by_month = built.select(&:used?).group_by { |line| line.at.in_time_zone.to_date.beginning_of_month }
    (0...MONTHS).map do |offset|
      month = first >> offset
      { month: month, count: by_month[month].to_a.sum { |line| -line.change } }
    end
  end

  private

  def blocks
    @blocks ||= @organization.follower_email_blocks.includes(bought_by: :default_person).order(:created_at, :id).to_a
  end

  def welcome
    return @welcome if defined?(@welcome)

    @welcome = FollowerWelcome.existing(@organization)
  end

  # Oldest first, each with the bought balance after it.
  def built
    @built ||= begin
      lines = sent_lines + welcome_lines + block_lines
      lines.sort_by! { |line| [ line.at, order_of(line) ] }
      balance!(lines)
      lines
    end
  end

  def sent_lines
    @organization.follower_emails.newsletters.where.not(sent_at: nil).map do |email|
      count = email.recipient_count.to_i
      paid = [ email.paid_emails_used.to_i, count ].min
      Line.new(kind: :sent, at: email.sent_at, change: -count, included: count - paid, bought: paid, email: email)
    end
  end

  # One line per month of welcome emails, at the time of the month's last.
  def welcome_lines
    return [] unless welcome

    times = welcome.follower_email_deliveries.pluck(:created_at)
    @welcome_first = times.min
    @welcome_last = times.max
    all_included = welcome.paid_emails_used.to_i.zero?
    times.group_by { |time| time.in_time_zone.to_date.beginning_of_month }.map do |month, copies|
      Line.new(kind: :welcome, at: copies.max, change: -copies.size, email: welcome, month: month,
               included: (copies.size if all_included), bought: (0 if all_included))
    end
  end

  def block_lines
    blocks.flat_map do |block|
      bought = Line.new(kind: :bought, at: block.created_at, change: block.emails, bought: block.emails, block: block)
      next [ bought ] unless block.refunded?

      [ bought, Line.new(kind: :refunded, at: block.refunded_at, change: -block.emails, bought: block.emails, block: block) ]
    end
  end

  # At the same moment a purchase comes before the email it was bought for.
  def order_of(line) = line.purchase? ? 0 : 1

  def balance!(lines)
    welcome_paid = welcome ? welcome.paid_emails_used.to_i : 0
    running = 0
    lines.each do |line|
      running += bought_change(line)
      after =
        if welcome_paid.zero? || @welcome_first.nil? then running
        elsif line.at >= @welcome_last then running - welcome_paid
        elsif line.at < @welcome_first then running
        end
      line.bought_after = after if after && after >= 0
    end
  end

  def bought_change(line)
    case line.kind
    when :bought then line.bought
    when :refunded then -line.bought
    when :sent then -line.bought
    else 0 # welcome emails: see balance!
    end
  end
end
