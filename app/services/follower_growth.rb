# frozen_string_literal: true

# The numbers behind Newsletters' Metrics page: how many people joined in a
# period (the periods the Money hub and Ticketing use), day by day, and the
# first way each of them arrived. Only people on one of the organization's
# lists count as following, as everywhere else in Newsletters. Days are the
# organization's own (Time.zone, set for the request).
#
# Also the followers who have gone quiet: sent at least three emails in the
# last six months, and opened none. Opens are approximate (some mail apps
# never fetch an email's pictures), and every place that shows these people
# says so.
class FollowerGrowth
  # group => [what it is called, the FollowerSource kinds in it]. A follower
  # with no source was added by hand before sources were kept.
  GROUPS = {
    "tickets" => [ "Bought tickets", %w[checkout] ],
    "signup" => [ "Signed up themselves", %w[page signup] ],
    "course" => [ "Course sign-ups", %w[course] ],
    "hand" => [ "Added by you", %w[manual paste contacts upload api added_by_share] ],
    "shared" => [ "From other organizations", %w[shared] ]
  }.freeze
  DEFAULT_PERIOD = :last_30_days
  QUIET_AFTER = 6.months
  QUIET_EMAILS = 3

  attr_reader :period

  # period: a key of FinancialSummaryService::PERIODS; anything else is the
  # default.
  def initialize(organization, period: DEFAULT_PERIOD)
    @organization = organization
    @period = FinancialSummaryService::PERIODS.keys.find { |key| key.to_s == period.to_s } || DEFAULT_PERIOD
  end

  def all_time? = @period == :all_time

  # The period's times, or nil for all time.
  def range
    return @range if defined?(@range)

    @range = FinancialSummaryService::PERIODS.fetch(@period).call
  end

  # How the period reads in a sentence: "this week", "in the last 30 days".
  def period_words
    words = FinancialSummaryService::PERIOD_LABELS.fetch(@period).downcase
    %i[last_30_days last_90_days].include?(@period) ? "in the #{words}" : words
  end

  def following
    @following ||= @organization.followers.where(id: MailingListMembership.where(mailing_list_id: @organization.mailing_lists.active.select(:id)).select(:follower_id))
  end

  def total = @total ||= following.subscribed.count

  # Everyone following who joined in the period, whatever became of them.
  def joined_scope
    range ? following.where(followers: { created_at: range }) : following
  end

  def joined = joined_times.size

  # Who unsubscribed in the period and has not come back (coming back
  # clears the time they left).
  def unsubscribed
    @unsubscribed ||= begin
      left = following.where(status: "unsubscribed")
      left = left.where(followers: { unsubscribed_at: range }) if range
      left.count
    end
  end

  # { "2026-12-01" => 3, ... }: new followers on each day of the period,
  # every day there, through today. All time starts the day the first
  # follower joined. The shape the shared line chart draws.
  def daily
    @daily ||= begin
      first = range ? range.begin.to_date : joined_times.min&.in_time_zone&.to_date
      last = [ range&.end&.to_date, Date.current ].compact.min
      if first.nil? || last < first
        {}
      else
        counts = joined_times.each_with_object(Hash.new(0)) { |at, found| found[at.in_time_zone.to_date] += 1 }
        (first..last).to_h { |day| [ day.iso8601, counts[day] ] }
      end
    end
  end

  # [[what the group is called, people]] for the period's new followers:
  # each counted once, by the first way they arrived. Only the groups anyone
  # arrived by, most people first.
  def arrived
    @arrived ||= begin
      by_kind = FollowerSource.from(first_sources(joined_scope), :firsts).group("firsts.kind").count
      counts = Hash.new(0)
      by_kind.each { |kind, people| counts[group_for(kind)] += people }
      counts["hand"] += joined - by_kind.values.sum
      GROUPS.keys.select { |group| counts[group].positive? }.sort_by { |group| [ -counts[group], GROUPS.keys.index(group) ] }
            .map { |group| [ GROUPS[group].first, counts[group] ] }
    end
  end

  # Followers still subscribed and on a list who were sent at least three
  # emails in the last six months and opened none. Only emails whose opens
  # were counted are looked at: one sent before CocoScout counted opens
  # says nothing about who read it.
  def quiet
    @quiet ||= begin
      counted = @organization.follower_emails.newsletters.where(sent_at: QUIET_AFTER.ago..)
                             .where("EXISTS (SELECT 1 FROM follower_email_deliveries d WHERE d.follower_email_id = follower_emails.id AND d.opened_at IS NOT NULL)")
      ids = FollowerEmailDelivery.where(follower_email_id: counted.select(:id), status: %w[sent delivered]).where.not(follower_id: nil)
                                 .group(:follower_id).having("COUNT(*) >= ? AND COUNT(opened_at) = 0", QUIET_EMAILS).pluck(:follower_id)
      following.subscribed.where(id: ids)
    end
  end

  def quiet_ids = quiet.pluck(:id)

  private

  def joined_times
    @joined_times ||= joined_scope.pluck(:created_at)
  end

  # Each follower's earliest source: (follower_id, kind).
  def first_sources(scope)
    FollowerSource.where(follower_id: scope.select(:id))
                  .select("DISTINCT ON (follower_sources.follower_id) follower_sources.follower_id, follower_sources.kind")
                  .order(Arel.sql("follower_sources.follower_id, follower_sources.occurred_at, follower_sources.id"))
  end

  def group_for(kind)
    GROUPS.find { |_, (_, kinds)| kinds.include?(kind) }&.first || "hand"
  end
end
