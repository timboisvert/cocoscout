# frozen_string_literal: true

# What an issue of The Scouting Report did, for its page on Superadmin
# (newsletters plan, step 5): how many copies went, were delivered, opened
# and clicked, each link's clicks, who bounced and who stopped the report
# since, the same by organization, and how many organizations opened a
# feature from the issue within a week of it going out.
#
# Opens are approximate (FollowerEmailTracking says why), and the page says
# so. "Opened a feature" is counted from the issue's own buttons: a reader
# who followed one into their organization. Someone who went to the feature
# another way isn't counted.
class ScoutingReportStats
  FEATURE_LINK = "/scouting-report/open/"
  FEATURE_WINDOW = 7.days

  Link = Struct.new(:words, :url, :clicks, :people)
  Row = Struct.new(:organization, :plan, :sent, :opened, :clicked)

  def initialize(email)
    @email = email
  end

  def copies = @email.follower_email_deliveries

  def by_status = @by_status ||= copies.group(:status).count

  # Left CocoScout: everything but a copy that never went.
  def sent = @sent ||= by_status.slice("sent", "delivered", "bounced", "complained").values.sum
  def delivered = by_status["delivered"].to_i
  def bounced = by_status["bounced"].to_i
  def complained = by_status["complained"].to_i
  def failed = by_status["failed"].to_i
  def skipped = by_status["skipped"].to_i
  def queued = by_status["queued"].to_i
  def opened = @opened ||= copies.opened.count
  def clicked = @clicked ||= copies.clicked.count

  # Readers of this issue who have stopped The Scouting Report since it went.
  def stopped
    return 0 unless @email.sent_at

    @stopped ||= User.where(id: copies.where.not(user_id: nil).select(:user_id)).where(scouting_report_stopped_at: @email.sent_at..).count
  end

  def percent(part, whole = sent)
    whole.to_i.positive? ? (part * 100.0 / whole).round : 0
  end

  # Each link's clicks and how many people clicked it, most clicked first. A
  # feature button is one link however many organizations it opened in.
  def links
    @links ||= begin
      people = FollowerEmailClick.where(follower_email_link_id: link_rows.map(&:id)).group(:follower_email_link_id)
                                 .distinct.count(:follower_email_delivery_id)
      link_rows.group_by { |link| plain_url(link.url) }.map do |url, rows|
        Link.new(words_for(url), url, rows.sum(&:clicks_count), rows.sum { |row| people[row.id].to_i })
      end.sort_by { |link| [ -link.clicks, link.words ] }
    end
  end

  # One row per organization a copy was written for.
  def organizations
    @organizations ||= begin
      counts = copies.where.not(organization_id: nil).group(:organization_id)
                     .pluck(:organization_id, Arel.sql("COUNT(*) FILTER (WHERE status IN ('sent','delivered','bounced','complained'))"),
                            Arel.sql("COUNT(opened_at)"), Arel.sql("COUNT(clicked_at)"))
      found = Organization.where(id: counts.map(&:first)).index_by(&:id)
      counts.filter_map do |id, sent_to, opens, clicks|
        organization = found[id]
        organization && Row.new(organization, ScoutingReport.plan_label(organization), sent_to, opens, clicks)
      end.sort_by { |row| [ -row.clicked, -row.opened, row.organization.name.to_s.downcase ] }
    end
  end

  # How many organizations had a reader open a feature from the issue within
  # a week of it going out, and the same for each feature:
  # { "Newsletters" => 4, ... }.
  def feature_organizations
    @feature_organizations ||= feature_clicks.distinct.count("follower_email_deliveries.organization_id")
  end

  def features
    @features ||= begin
      pairs = feature_clicks.distinct.pluck("follower_email_links.url", "follower_email_deliveries.organization_id")
      pairs.group_by { |url, _| words_for(plain_url(url)) }.transform_values { |rows| rows.map(&:last).uniq.size }
           .sort_by { |words, organizations| [ -organizations, words ] }.to_h
    end
  end

  private

  def link_rows = @link_rows ||= @email.follower_email_links.order(:position).to_a

  def feature_clicks
    scope = FollowerEmailClick.joins("INNER JOIN follower_email_links ON follower_email_links.id = follower_email_clicks.follower_email_link_id")
                              .joins("INNER JOIN follower_email_deliveries ON follower_email_deliveries.id = follower_email_clicks.follower_email_delivery_id")
                              .where(follower_email_links: { follower_email_id: @email.id })
                              .where("follower_email_links.url LIKE ?", "%#{FEATURE_LINK}%")
                              .where.not(follower_email_deliveries: { organization_id: nil })
    @email.sent_at ? scope.where(follower_email_clicks: { created_at: ..(@email.sent_at + FEATURE_WINDOW) }) : scope
  end

  # A feature button's address without the organization it opens in.
  def plain_url(url)
    return url unless url.include?(FEATURE_LINK)

    url.sub(/[?&]o=\d+\z/, "")
  end

  def words_for(url)
    key = url[%r{#{Regexp.escape(FEATURE_LINK)}([a-z_]+)}, 1]
    feature = key && ScoutingReport::FEATURES.dig(key, 0)
    feature ? "Open #{feature}" : url.sub(%r{\Ahttps?://(www\.)?}, "").chomp("/")
  end
end
