# frozen_string_literal: true

module Manage
  # One follower's own page (newsletters plan, step 7): how they joined, the
  # lists they are on, every email they got and what they did with it, and
  # what they bought from one.
  class FollowersController < ManageController
    # Followers over time by where they came from, and the ones who have
    # gone quiet.
    def growth
      @growth = FollowerGrowth.new(Current.organization)
      quiet = @growth.quiet
      @quiet_total = quiet.count
      @quiet = quiet.includes(:follower_sources).order(Arel.sql("LOWER(COALESCE(NULLIF(followers.name, ''), followers.email))")).limit(100).to_a
    end

    def show
      @follower = Current.organization.followers.includes(follower_sources: %i[production added_by_person mailing_list]).find(params[:id])
      @lists = @follower.mailing_lists.own.where(organization_id: Current.organization.id).order(:name).to_a
      @sources = @follower.follower_sources.sort_by(&:occurred_at).reverse
      @deliveries = @follower.follower_email_deliveries.joins(:follower_email).includes(:follower_email)
                             .where(follower_emails: { organization_id: Current.organization.id, kind: "newsletter" })
                             .order(Arel.sql("COALESCE(follower_email_deliveries.sent_at, follower_email_deliveries.created_at) DESC")).limit(100).to_a
      emails = @deliveries.map(&:follower_email).uniq
      keys = emails.to_h { |email| [ email.campaign_key, email.id ] }
      # What they bought from each email: paid orders from its links, in
      # their own address.
      @bought = {}
      if keys.any?
        orders = FollowerEmailSales.orders_for(Current.organization)
                                   .where("ticket_orders.utm ->> 'campaign' IN (?)", keys.keys).where("LOWER(ticket_orders.buyer_email) = ?", @follower.email)
        tickets = Ticket.where(ticket_order_id: orders.select(:id)).group(:ticket_order_id).count
        orders.pluck(:id, Arel.sql("ticket_orders.utm ->> 'campaign'"), :total_cents).each do |id, key, cents|
          row = @bought[keys[key]] ||= { tickets: 0, cents: 0 }
          row[:tickets] += tickets[id].to_i
          row[:cents] += cents.to_i
        end
      end
      @bounce = @follower.follower_email_deliveries.where(status: "bounced").order(failed_at: :desc).first
      went = @deliveries.select { |delivery| %w[sent delivered].include?(delivery.status) }
      @opened = went.count(&:opened_at)
      @clicked = went.count(&:clicked_at)
      @went = went.size
    end
  end
end
