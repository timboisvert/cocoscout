# frozen_string_literal: true

module Manage
  # Followers (the redesign; Tim, 2026-12-07): the page the lists moved to,
  # how the list is growing, and one follower's own page (newsletters plan,
  # step 7): how they joined, the lists they are on, every email they got
  # and what they did with it, and what they bought from one.
  class FollowersController < ManageController
    PER_PAGE = 50

    # Followers: where people join the list (FollowerPlaces), the
    # organization's lists, and everyone following it, searchable and
    # filtered by where they joined.
    def index
      organization = Current.organization
      @main_list = MailingList.main_for!(organization)
      @lists = organization.mailing_lists.active.main_first.to_a
      @archived_lists = organization.mailing_lists.where.not(archived_at: nil).order(:name).to_a
      @list_counts = MailingListMembership.joins(:follower).where(mailing_list_id: @lists.map(&:id), followers: { status: "subscribed" })
                                          .group(:mailing_list_id).count
      @collects = MailingListProduction.where(mailing_list_id: @lists.map(&:id)).group(:mailing_list_id).count
      # The boxes other organizations' checkouts offer for this one
      # (SharedFollowers): the people who tick one are its own followers.
      @shared_lists = SharedFollowers.lists_for_organization(organization).to_a

      places = FollowerPlaces.new(organization)
      @place_counts = places.counts
      @following = @place_counts.values.sum
      # Each organization that sells its tickets is a place of its own in
      # "Joined from", by name (Tim, 2026-12-07: one dropdown, never a pill
      # for each organization).
      through = @shared_lists.to_h { |box| [ box, places.following.where(id: SharedFollowers.joined_through(organization, box).select(:id)) ] }
      @box_counts = through.transform_values(&:count).select { |_, people| people.positive? }
      @from_box = @box_counts.keys.find { |box| params[:from].to_s == "box-#{box.id}" }
      @from = @from_box ? "box-#{@from_box.id}" : params[:from].presence_in(@place_counts.keys)
      @q = params[:q].to_s.strip
      scope = if @from_box then through[@from_box]
      elsif @from then places.joined_at(@from)
      else places.following
      end
      # By name, or by address for the organization's own followers: an
      # address that is partly hidden can't be searched for.
      if @q.present?
        scope = scope.where("followers.name ILIKE :q OR (followers.email ILIKE :q AND followers.id NOT IN (:hidden))",
                            q: "%#{Follower.sanitize_sql_like(@q)}%", hidden: Follower.through_others_only.select(:id))
      end
      @total = scope.count
      @pages = (@total / PER_PAGE.to_f).ceil
      @page = params[:page].to_i.clamp(1, [ @pages, 1 ].max)
      @followers = scope.includes(:person, follower_sources: [ :production, :added_by_person, { mailing_list: { source_list: :organization } } ])
                        .order(created_at: :desc, id: :desc).offset((@page - 1) * PER_PAGE).limit(PER_PAGE).to_a
    end

    # Newsletters' Metrics page: new followers in a period (the Period
    # select; the last 30 days unless one is chosen), how they arrived, and
    # the ones who have gone quiet.
    def growth
      @growth = FollowerGrowth.new(Current.organization, period: params[:period])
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
