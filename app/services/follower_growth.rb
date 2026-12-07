# frozen_string_literal: true

# Followers over time, by where they came from (newsletters plan, step 7):
# how many joined in each of the last twelve months, split by the first way
# each arrived. Only people on one of the organization's lists count as
# following, as everywhere else in Newsletters.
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
  MONTHS = 12
  QUIET_AFTER = 6.months
  QUIET_EMAILS = 3

  def initialize(organization)
    @organization = organization
  end

  def following
    @following ||= @organization.followers.where(id: MailingListMembership.where(mailing_list_id: @organization.mailing_lists.active.select(:id)).select(:follower_id))
  end

  def total = @total ||= following.subscribed.count

  # [{ month: Date, counts: { group => n }, total: n }], oldest first.
  def months
    @months ||= begin
      first_month = Date.current.beginning_of_month << (MONTHS - 1)
      rows = following.where(followers: { created_at: first_month.. }).pluck(:id, :created_at)
      kinds = first_kinds(rows.map(&:first))
      by_month = Hash.new { |hash, key| hash[key] = Hash.new(0) }
      rows.each { |id, created_at| by_month[created_at.in_time_zone.to_date.beginning_of_month][group_for(kinds[id])] += 1 }
      (0...MONTHS).map do |offset|
        month = first_month >> offset
        counts = GROUPS.keys.index_with { |group| by_month[month][group] }
        { month: month, counts: counts, total: counts.values.sum }
      end
    end
  end

  # Only the groups anyone arrived by, in their fixed order.
  def groups_used
    GROUPS.keys.select { |group| months.any? { |row| row[:counts][group].positive? } }
  end

  def joined = months.sum { |row| row[:total] }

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

  # Each follower's earliest source.
  def first_kinds(ids)
    return {} if ids.empty?

    FollowerSource.where(follower_id: ids).order(:occurred_at, :id).pluck(:follower_id, :kind)
                  .each_with_object({}) { |(id, kind), found| found[id] ||= kind }
  end

  def group_for(kind)
    GROUPS.find { |_, (_, kinds)| kinds.include?(kind) }&.first || "hand"
  end
end
