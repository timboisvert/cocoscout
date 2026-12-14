# frozen_string_literal: true

module Manage
  # Memberships (advanced ticketing §2b; redrawn 2026-12-09): every level
  # side by side with the menu of perks down the left, edited in place; the
  # members; and one member's page.
  class TicketMembershipsController < Manage::TicketingBaseController
    VIEWS = { "active" => "Active", "ended" => "Ended", "everyone" => "Everyone" }.freeze

    def index
      org = Current.organization
      @levels = org.ticket_membership_levels.in_order.to_a
      @counts = org.ticket_memberships.live.group(:ticket_membership_level_id).count
      @numbers = numbers(org)
      @members_url = tickets_members_url(org: TicketingProfile.for(org).slug)

      @q = params[:q].to_s.squish
      @view = VIEWS.key?(params[:show]) ? params[:show] : "active"
      @level = @levels.find { |level| level.id == params[:level].to_i }
      scope = org.ticket_memberships.where.not(status: "pending").includes(:level)
      scope = scope.where(ticket_membership_level_id: @level.id) if @level
      scope = case @view
      when "active" then scope.live
      when "ended" then scope.where("ticket_memberships.status <> 'active' OR ticket_memberships.ends_on < ?", Date.current)
      else scope
      end
      scope = scope.where("holder_name ILIKE :q OR holder_email ILIKE :q", q: "%#{ActiveRecord::Base.sanitize_sql_like(@q)}%") if @q.present?
      @member_count = scope.count
      @memberships = scope.order(:ends_on, :holder_name).limit(200).to_a
    end

    # "Add a level": a name, and it joins the grid as a draft with no perks.
    def create
      org = Current.organization
      @level = org.ticket_membership_levels.new(level_params.merge(position: (org.ticket_membership_levels.maximum(:position) || 0) + 1))
      if @level.save
        redirect_to manage_ticket_memberships_path, notice: "#{@level.name} added#{@level.status == 'on_sale' ? ' and on sale' : '. Turn on its perks, give it a price, and put it on sale'}."
      else
        redirect_to manage_ticket_memberships_path, alert: @level.errors.full_messages.to_sentence
      end
    end

    # The grid, saved whole: every level's name, price, status, and perks.
    def update
      levels = Current.organization.ticket_membership_levels.where(id: params[:levels]&.keys).index_by { |level| level.id.to_s }
      TicketMembershipLevel.transaction do
        params[:levels]&.each do |id, raw|
          level = levels[id] or next
          level.update!(grid_params(raw))
        end
      end
      redirect_to manage_ticket_memberships_path, notice: "Saved. Today's members keep the perks they joined with until their membership ends."
    rescue ActiveRecord::RecordInvalid => e
      redirect_to manage_ticket_memberships_path, alert: "#{e.record.name.presence || 'A level'}: #{e.record.errors.full_messages.to_sentence}."
    end

    def destroy
      level = Current.organization.ticket_membership_levels.find(params[:id])
      if level.memberships.exists?
        level.update!(status: "closed")
        redirect_to manage_ticket_memberships_path, notice: "#{level.name} has members, so it's closed rather than removed."
      else
        level.destroy!
        redirect_to manage_ticket_memberships_path, notice: "#{level.name} removed."
      end
    end

    # One member: the membership, what was purchased with it, and ending it.
    def show
      @membership = Current.organization.ticket_memberships.where.not(status: "pending").includes(:level).find_by!(token: params[:token])
      @orders = @membership.ticket_orders.was_paid.includes(:tickets, ticket_listing: [ :show, :production ]).order(created_at: :desc).to_a
      @renewal = Current.organization.ticket_memberships.where.not(status: "pending").find_by(renewed_from_id: @membership.id)
      @refunds = @membership.refunds.succeeded.order(:created_at).to_a
      @saved = Ticketing::MembershipRefunds.saved(@membership)
    end

    # Refund, all or part (Ticketing::MembershipRefunds): the amount is typed
    # as dollars. All of what's left ends the membership; part keeps it.
    def refund
      membership = Current.organization.ticket_memberships.where.not(status: "pending").find_by!(token: params[:token])
      refund = Ticketing::MembershipRefunds.refund!(membership, amount_cents: dollars(params[:amount]), by: Current.user)
      who = membership.holder_name.presence || membership.holder_email.presence || "the member"
      ended = membership.reload.status == "canceled" && membership.refundable_cents.zero?
      notice = "#{ActiveSupport::NumberHelper.number_to_currency(refund.amount_cents / 100.0)} was refunded to #{who}." +
               (ended ? " The membership has ended." : "")
      redirect_to manage_ticket_membership_path(membership.token), notice: notice, status: :see_other
    rescue Ticketing::MembershipRefunds::Error => e
      redirect_to manage_ticket_membership_path(params[:token]), alert: e.message, status: :see_other
    end

    # Ending a membership by hand. It does not refund it.
    def cancel
      membership = Current.organization.ticket_memberships.find_by!(token: params[:token])
      membership.update!(status: "canceled")
      redirect_to manage_ticket_membership_path(membership.token), notice: "#{membership.holder_name.presence || membership.holder_email} is no longer a member."
    end

    private

    def numbers(org)
      live = org.ticket_memberships.live
      paid = org.ticket_memberships.where.not(status: "pending")
      {
        members: live.count,
        joined: paid.where(renewed_from_id: nil, paid_at: Time.current.all_month).count,
        renewing: live.where(ends_on: ..(Date.current + 30)).count,
        dues_cents: paid.where(paid_at: Time.current.all_year).sum(:price_cents),
        tickets: Ticket.joins(:ticket_order).where(status: Ticket::SOLD_STATUSES)
                       .where(ticket_orders: { organization_id: org.id, created_at: Time.current.all_year })
                       .where.not(ticket_orders: { ticket_membership_id: nil }).where("tickets.discount_cents > 0").count
      }
    end

    def level_params
      raw = params.require(:ticket_membership_level).permit(:name, :description, :price, :period_months, :status, :discount_percent, :presale_days,
                                                            :free_exchanges, :better_seats, :section_upgrade, :extras)
      raw[:price_cents] = dollars(raw.delete(:price)) if raw.key?(:price)
      raw
    end

    # One column of the grid. A number behind a switch that is off is none.
    def grid_params(raw)
      on = ->(key) { raw[key].to_s == "1" }
      {
        name: raw[:name].to_s.squish, status: raw[:status], price_cents: dollars(raw[:price]), period_months: raw[:period_months].to_i,
        discount_percent: on.call(:discount_on) ? raw[:discount_percent].to_i : 0,
        presale_days: on.call(:presale_on) ? raw[:presale_days].to_i : 0,
        free_exchanges: on.call(:free_exchanges), better_seats: on.call(:better_seats), section_upgrade: on.call(:section_upgrade),
        extras: raw[:extras].to_s.strip, description: raw[:description].to_s.strip.presence
      }
    end

    def dollars(value) = (value.to_s.delete("$, ").to_f * 100).round
  end
end
