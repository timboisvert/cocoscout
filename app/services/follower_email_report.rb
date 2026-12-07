# frozen_string_literal: true

# What a sent newsletter did (newsletters plan, step 7): how many copies
# went, were opened, and were clicked, its clicks link by link, and each
# reader's own line. Opens and clicks are CocoScout's own count
# (FollowerEmailTracking). Opens are approximate, and every page that shows
# them says so.
#
# "Bought" is a paid order made from one of the email's links by a buyer
# with the reader's address, at this organization or the one that sells its
# dates under contract (FollowerEmailSales).
class FollowerEmailReport
  SHOWS = {
    "all" => "Everyone", "opened" => "Opened", "clicked" => "Clicked", "bought" => "Bought",
    "unopened" => "Didn't open", "bounced" => "Bounced", "unsubscribed" => "Unsubscribed"
  }.freeze
  PER_PAGE = 50

  Line = Struct.new(:delivery, :follower, :state, :bought_tickets, :bought_cents, :unsubscribed)

  attr_reader :email, :query, :show, :page

  def initialize(email, query: nil, show: nil, page: 1)
    @email = email
    @query = query.to_s.strip
    @show = show.to_s.presence_in(SHOWS.keys) || "all"
    @page = [ page.to_i, 1 ].max
  end

  def deliveries = email.follower_email_deliveries

  # Copies that left: everything but one that never went.
  def went = @went ||= deliveries.went.count
  def delivered = @delivered ||= deliveries.where(status: "delivered").count
  def opened = @opened ||= deliveries.opened.count
  def clicked = @clicked ||= deliveries.clicked.count
  def unopened = [ reached - opened, 0 ].max

  # What a rate is out of: the copies that arrived, or, before Mailgun has
  # said, the ones that left.
  def reached = delivered.positive? ? delivered : went

  def open_rate = rate(opened)
  def click_rate = rate(clicked)

  # Each link the email carried: [FollowerEmailLink, readers who clicked it].
  def links
    @links ||= begin
      readers = FollowerEmailClick.where(follower_email_link_id: email.follower_email_links.select(:id))
                                  .group(:follower_email_link_id).distinct.count(:follower_email_delivery_id)
      email.follower_email_links.order(clicks_count: :desc, position: :asc).map { |link| [ link, readers[link.id].to_i ] }
    end
  end

  # { address => { tickets:, cents: } } for buyers who came from this email.
  def bought
    @bought ||= begin
      orders = email.ticket_orders
      tickets = Ticket.where(ticket_order_id: orders.select(:id)).group(:ticket_order_id).count
      orders.pluck(:id, :buyer_email, :total_cents).each_with_object({}) do |(id, address, cents), result|
        row = result[address.to_s.strip.downcase] ||= { tickets: 0, cents: 0 }
        row[:tickets] += tickets[id].to_i
        row[:cents] += cents.to_i
      end
    end
  end

  def scope
    rows = deliveries.where.not(follower_id: nil).joins(:follower)
    rows = case show
    when "opened" then rows.where.not(follower_email_deliveries: { opened_at: nil })
    when "clicked" then rows.where.not(follower_email_deliveries: { clicked_at: nil })
    when "unopened" then rows.merge(FollowerEmailDelivery.went).where(follower_email_deliveries: { opened_at: nil })
    when "bounced" then rows.where(follower_email_deliveries: { status: %w[bounced complained] })
    when "bought" then rows.where("LOWER(follower_email_deliveries.email) IN (?)", bought.keys.presence || [ "" ])
    when "unsubscribed" then rows.where(followers: { status: "unsubscribed" }).where("followers.unsubscribed_at >= ?", email.sent_at || Time.current)
    else rows
    end
    if query.present?
      # By name, or by address for the organization's own followers: an
      # address that is partly hidden can't be searched for.
      rows = rows.where("followers.name ILIKE :q OR (followers.email ILIKE :q AND followers.id NOT IN (:hidden))",
                        q: "%#{Follower.sanitize_sql_like(query)}%", hidden: Follower.through_others_only.select(:id))
    end
    rows
  end

  def total = @total ||= scope.count
  def pages = (total / PER_PAGE.to_f).ceil

  def lines
    @lines ||= scope.includes(follower: :follower_sources)
                    .order(Arel.sql("LOWER(COALESCE(NULLIF(followers.name, ''), followers.email))"))
                    .offset((page - 1) * PER_PAGE).limit(PER_PAGE).map { |delivery| line_for(delivery) }
  end

  # Every line, for the download: only the organization's own followers.
  # Followers who came through another organization's ticket sales never
  # leave CocoScout (Follower.downloadable).
  def download_lines
    scope.where(followers: { id: Follower.downloadable.select(:id) }).includes(follower: :follower_sources)
         .order(Arel.sql("LOWER(COALESCE(NULLIF(followers.name, ''), followers.email))")).map { |delivery| line_for(delivery) }
  end

  def left_out_of_download = scope.where(followers: { id: Follower.through_others_only.select(:id) }).count

  def self.state_words(line)
    case line.state
    when :bounced then "Bounced"
    when :complained then "Marked as spam"
    when :clicked then "Clicked"
    when :opened then "Opened"
    when :delivered then "Delivered"
    when :sent then "On its way"
    when :skipped then "Left out"
    else "Not sent"
    end
  end

  # All sent emails side by side:
  # [{ email:, sent:, open_rate:, click_rate:, tickets:, cents:, cost_cents: }].
  def self.compare(organization, emails)
    return [] if emails.empty?

    ids = emails.map(&:id)
    copies = FollowerEmailDelivery.where(follower_email_id: ids)
    went = copies.went.group(:follower_email_id).count
    delivered = copies.where(status: "delivered").group(:follower_email_id).count
    opened = copies.opened.group(:follower_email_id).count
    clicked = copies.clicked.group(:follower_email_id).count
    sales = FollowerEmailSales.for(organization, emails)
    costs = EmailCost.for_emails(organization, emails)
    emails.map do |email|
      reached = delivered[email.id].to_i.positive? ? delivered[email.id].to_i : went[email.id].to_i
      { email: email, sent: went[email.id].to_i,
        open_rate: reached.positive? ? (opened[email.id].to_i * 100.0 / reached) : nil,
        click_rate: reached.positive? ? (clicked[email.id].to_i * 100.0 / reached) : nil,
        tickets: sales.dig(email.id, :tickets).to_i, cents: sales.dig(email.id, :cents).to_i, cost_cents: costs[email.id].to_i }
    end
  end

  private

  def rate(count) = reached.positive? ? (count * 100.0 / reached) : nil

  def line_for(delivery)
    follower = delivery.follower
    sale = bought[delivery.email.to_s.strip.downcase]
    state =
      if delivery.status == "bounced" then :bounced
      elsif delivery.status == "complained" then :complained
      elsif delivery.clicked_at then :clicked
      elsif delivery.opened_at then :opened
      elsif delivery.status == "delivered" then :delivered
      elsif delivery.status == "sent" then :sent
      elsif delivery.status == "skipped" then :skipped
      else :waiting
      end
    left = follower.status == "unsubscribed" && follower.unsubscribed_at && email.sent_at && follower.unsubscribed_at >= email.sent_at
    Line.new(delivery, follower, state, sale ? sale[:tickets] : 0, sale ? sale[:cents] : 0, left)
  end
end
