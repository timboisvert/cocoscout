# frozen_string_literal: true

module Ticketing
  # "Ticket packages" (Tim, 2026-12-09): the one page for
  # what an organization sells around its tickets, apart from everyday
  # sales: seasons, multi-show passes, memberships, and group sales. What
  # the page says about each, its four numbers, what is waiting on the box
  # office, and one search across everyone who holds one.
  class ProgramsPage
    # Tim chose the two-word name on 2026-12-09, from "Seasons, memberships, and groups".
    NAME = "Ticket packages"
    SUBSCRIBED = %w[active renewal_open renewed released].freeze
    LISTED = 6
    FOUND = 8

    Found = Struct.new(:kind, :name, :detail, :path, keyword_init: true)
    Waiting = Struct.new(:words, :action, :path, keyword_init: true)

    attr_reader :organization

    def initialize(organization)
      @organization = organization
    end

    # --- Seasons

    def seasons = @seasons ||= organization.ticket_passes.where(kind: "subscription").order(created_at: :desc).to_a

    def subscriptions = organization.ticket_subscriptions.where.not(status: %w[pending canceled])

    # season id => how many subscribers it has.
    def subscriber_counts
      @subscriber_counts ||= subscriptions.where(status: SUBSCRIBED).group(:ticket_pass_id).count
    end

    # season id => invited to renew into it, and not yet renewed.
    def renewal_counts
      @renewal_counts ||= subscriptions.where(status: "renewal_open").group(:renewal_pass_id).count
    end

    # --- Multi-show passes

    def passes = @passes ||= organization.ticket_passes.where.not(kind: "subscription").includes(pass_shows: { ticket_listing: :show }).order(created_at: :desc).to_a

    def holdings
      TicketPassHolding.where(organization_id: organization.id, ticket_pass_id: passes.map(&:id)).where.not(status: "pending")
    end

    # pass id => how many were sold.
    def sold_counts
      @sold_counts ||= begin
        held = holdings.where(status: %w[active ended]).group(:ticket_pass_id).count
        passes.to_h { |pass| [ pass.id, pass.credit_kind? ? held[pass.id].to_i : pass.sold_count ] }
      end
    end

    # --- Memberships

    def levels = @levels ||= organization.ticket_membership_levels.in_order.to_a
    def memberships = organization.ticket_memberships.where.not(status: "pending")
    def member_counts = @member_counts ||= organization.ticket_memberships.live.group(:ticket_membership_level_id).count
    def members_renewing = @members_renewing ||= organization.ticket_memberships.live.where(ends_on: ..(Date.current + 30)).count

    # --- Group sales

    # Blocks on dates still to come, soonest first.
    def groups
      @groups ||= TicketGroupBooking.where(organization_id: organization.id).live.joins(ticket_listing: :show)
                                    .where("shows.date_and_time >= ?", Time.current.beginning_of_day)
                                    .includes(:invoice, ticket_listing: [ :show, :production ]).order("shows.date_and_time", :id).to_a
    end

    # --- The four numbers

    def numbers
      current = subscriptions.where(status: %w[active renewal_open])
      {
        subscribers: current.count, subscriber_seats: current.sum(:quantity),
        members: member_counts.values.sum, members_renewing: members_renewing,
        passes_on_sale: passes.count { |pass| pass.status == "on_sale" },
        pass_holders: holdings.where(status: "active").where("ends_on >= ?", Date.current).count,
        groups: groups.size, group_seats: groups.sum(&:seats), groups_unpaid: groups.count(&:booked?)
      }
    end

    # What Ticketing's home says under the one card.
    def card_line
      n = numbers
      parts = []
      parts << "#{count(n[:subscribers], 'subscriber')}" if n[:subscribers].positive?
      parts << "#{count(n[:members], 'member')}" if n[:members].positive?
      parts << "#{count(n[:pass_holders], 'pass holder')}" if n[:pass_holders].positive?
      parts << "#{count(n[:groups], 'group')}" if n[:groups].positive?
      parts.any? ? parts.to_sentence : "Season subscriptions, multi-show passes, memberships, and group sales"
    end

    # --- Waiting on the box office: only what is truly waiting.

    def waiting
      routes = Rails.application.routes.url_helpers
      list = []
      requests = subscriptions.where(status: "renewal_open").where.not(seat_requested_at: nil).where(seat_request_answered_at: nil).group(:renewal_pass_id).count
      seasons.each do |season|
        asked = requests[season.id].to_i
        next if asked.zero?

        list << Waiting.new(words: "#{count(asked, 'subscriber')} requested other seats for #{season.name}.", action: "Find seats",
                            path: routes.manage_ticket_pass_renewal_board_path(season, show: "requested"))
      end
      soon = Date.current..(Date.current + TicketGroupBooking::WARNING_DAYS)
      groups.select { |group| group.booked? && soon.cover?(group.release_on) }.each do |group|
        listing = group.ticket_listing
        list << Waiting.new(words: "#{group.name}'s #{count(group.seats, 'seat')} for #{listing.display_title} on #{listing.show.date_and_time.strftime('%A, %B %-d')} " \
                                   "go back on sale after #{group.release_on.strftime('%A, %B %-d')} unless the invoice is paid.",
                            action: "The group", path: routes.manage_ticket_listing_group_path(listing, group))
      end
      list
    end

    # --- One search across subscribers, members, pass holders, and groups.

    def search(query)
      query = query.to_s.squish
      return [] if query.length < 2

      routes = Rails.application.routes.url_helpers
      like = "%#{ActiveRecord::Base.sanitize_sql_like(query)}%"
      found = []
      subscriptions.where("buyer_name ILIKE :q OR buyer_email ILIKE :q", q: like).includes(:ticket_pass, :series).order(created_at: :desc).limit(FOUND).each do |sub|
        seats = sub.chooses_dates? ? "#{count(sub.quantity, 'seat')} in #{sub.zone_name}, chooses their dates" : [ sub.series&.name, sub.seat_labels.to_sentence ].compact_blank.join(" · ")
        found << Found.new(kind: "Subscriber", name: name_of(sub.buyer_name, sub.buyer_email), detail: "#{sub.ticket_pass.name} · #{seats} · #{sub.status_label}",
                           path: routes.manage_ticket_pass_path(sub.ticket_pass))
      end
      memberships.where("holder_name ILIKE :q OR holder_email ILIKE :q", q: like).includes(:level).order(ends_on: :desc).limit(FOUND).each do |member|
        standing = member.usable? ? "through #{member.ends_on.strftime('%B %-d, %Y')}" : (member.status == "active" ? "ended #{member.ends_on.strftime('%B %-d, %Y')}" : member.status_label.downcase)
        found << Found.new(kind: "Member", name: name_of(member.holder_name, member.holder_email), detail: "#{member.level.name} · #{standing}",
                           path: routes.manage_ticket_membership_path(member.token))
      end
      holdings.where("holder_name ILIKE :q OR holder_email ILIKE :q", q: like).includes(:ticket_pass).order(created_at: :desc).limit(FOUND).each do |holding|
        left = holding.status == "active" ? "#{count(holding.credits_left, 'admission')} left, until #{holding.ends_on.strftime('%B %-d, %Y')}" : holding.status.humanize.downcase
        found << Found.new(kind: "Pass holder", name: name_of(holding.holder_name, holding.holder_email), detail: "#{holding.ticket_pass.name} · #{left}",
                           path: routes.manage_ticket_pass_path(holding.ticket_pass))
      end
      TicketGroupBooking.where(organization_id: organization.id).where("name ILIKE :q OR contact_name ILIKE :q OR contact_email ILIKE :q", q: like)
                        .includes(ticket_listing: [ :show, :production ]).order(created_at: :desc).limit(FOUND).each do |group|
        listing = group.ticket_listing
        found << Found.new(kind: "Group", name: group.name,
                           detail: "#{group.contact_name} · #{count(group.seats, 'seat')} for #{listing.display_title}, #{listing.show.date_and_time.strftime('%B %-d, %Y')} · #{group.status_label}",
                           path: routes.manage_ticket_listing_group_path(listing, group))
      end
      found
    end

    private

    def count(number, word) = "#{ActiveSupport::NumberHelper.number_to_delimited(number)} #{number == 1 ? word : word.pluralize}"
    def name_of(name, email) = name.presence || email.presence || "No name given"
  end
end
