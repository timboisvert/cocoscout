# frozen_string_literal: true

# The numbers on the Newsletters home (the redesign; Tim, 2026-12-07: "basic
# stats… how my most recent ones have performed… how many new followers").
# Each is over a named stretch of time, and each is counted the way an
# email's own report counts it:
#
#   sent to      the copies that left (FollowerEmailReport#went)
#   opened       an email's own open rate, of the copies that arrived
#   clicked      the same, for clicks
#   tickets      paid orders that started from a link in the email
#                (FollowerEmailSales)
#
# "Opened, on average" is the average of each email's own rate, over the
# emails whose opens were counted: one sent before CocoScout counted opens
# says nothing about who read it (the rule FollowerGrowth#quiet uses).
class NewsletterHome
  SENT_WINDOW = 90.days
  NEW_WINDOW = 30.days
  WEEKS = 8
  RECENT = 5

  attr_reader :organization

  def initialize(organization, now: Time.current)
    @organization = organization
    @now = now
  end

  def sent_emails = organization.follower_emails.sent_or_sending

  # Whether anything was ever sent: before the first email the home is one
  # card, "Write your first email".
  def any_sent? = @any_sent ||= sent_emails.exists?

  # --- the four numbers ---

  def following = @following ||= places.following.count

  # People who joined in the last 30 days and still follow.
  def new_followers = places.following.where(followers: { created_at: (@now - NEW_WINDOW).. })
  def new_count = @new_count ||= new_followers.count
  def new_story = places.story(new_followers, "who joined in the last 30 days")
  def following_story = places.story(places.following, "following you")

  # One row per email sent in the last 90 days (FollowerEmailReport.compare).
  def window_rows
    @window_rows ||= FollowerEmailReport.compare(organization, sent_emails.where(sent_at: (@now - SENT_WINDOW)..).to_a)
  end

  def sent_count = window_rows.size
  def copies = window_rows.sum { |row| row[:sent] }
  def tickets = window_rows.sum { |row| row[:tickets] }
  def cents = window_rows.sum { |row| row[:cents] }

  def open_rate = average(:open_rate)
  def click_rate = average(:click_rate)

  # --- the latest email, and the recent ones ---

  def latest = @latest ||= sent_emails.first

  def latest_report = @latest_report ||= latest && FollowerEmailReport.new(latest)

  # { tickets:, cents:, buyers: } for the latest email.
  def latest_sales
    @latest_sales ||= begin
      bought = latest_report.bought
      { tickets: bought.values.sum { |row| row[:tickets] }, cents: bought.values.sum { |row| row[:cents] }, buyers: bought.size }
    end
  end

  # The link most readers followed in the latest email: [FollowerEmailLink,
  # clicks], or nil when no click was counted.
  def latest_top_link
    link = latest.follower_email_links.order(clicks_count: :desc, position: :asc).first
    link && link.clicks_count.positive? ? link : nil
  end

  def recent_rows
    @recent_rows ||= FollowerEmailReport.compare(organization, sent_emails.limit(RECENT).to_a)
  end

  # --- the right side ---

  # New followers by week, oldest first: [{ from: Date, count: n }]. The
  # last is this week so far.
  def weeks
    @weeks ||= begin
      this_week = @now.to_date.beginning_of_week
      first = this_week - (WEEKS - 1).weeks
      joined = places.following.where(followers: { created_at: first.beginning_of_day.. }).pluck(Arel.sql("followers.created_at"))
      by_week = joined.group_by { |time| time.in_time_zone.to_date.beginning_of_week }.transform_values(&:size)
      (0...WEEKS).map { |offset| { from: first + offset.weeks, count: by_week[first + offset.weeks].to_i } }
    end
  end

  def scheduled = @scheduled ||= organization.follower_emails.scheduled.limit(10).includes(scheduled_by: :default_person).to_a
  def drafts = @drafts ||= organization.follower_emails.drafts.limit(10).includes(created_by: :default_person).to_a

  def allowance = @allowance ||= FollowerEmailAllowance.new(organization)

  private

  def places = @places ||= FollowerPlaces.new(organization)

  # The average of the emails' own rates, over the ones whose opens were
  # counted. nil when none were.
  def average(key)
    counted = window_rows.select { |row| row[:open_rate].to_f.positive? }
    return nil if counted.empty?

    counted.sum { |row| row[key].to_f } / counted.size
  end
end
