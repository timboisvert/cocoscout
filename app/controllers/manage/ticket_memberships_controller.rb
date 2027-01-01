# frozen_string_literal: true

module Manage
  # Memberships (advanced ticketing §2b; three pages since 1.7, the plan's
  # §7): Members, with the four figures and the list; Levels, a row to read
  # per level and one window that adds or changes one; and Perks, the
  # organization's own list (TicketMembershipPerksController). And one
  # member's page.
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

    # Levels: what's sold on the members page, in this order.
    def levels
      org = Current.organization
      @levels = org.ticket_membership_levels.in_order.includes(:own_perks).to_a
      @counts = org.ticket_memberships.live.group(:ticket_membership_level_id).count
      @joined = org.ticket_memberships.distinct.pluck(:ticket_membership_level_id)
      @perks = org.ticket_membership_perks.in_order.to_a
      @members_url = tickets_members_url(org: ticketing_profile.slug)
    end

    # The level's window, adding one.
    def create
      org = Current.organization
      @level = org.ticket_membership_levels.new(position: (org.ticket_membership_levels.maximum(:position) || 0) + 1)
      save_level(@level, "#{params.dig(:ticket_membership_level, :name).to_s.squish} added.")
    end

    # The level's window, changing one. Its perks apply to people who join
    # from now on.
    def update
      level = Current.organization.ticket_membership_levels.find(params[:id])
      save_level(level, "Saved. Today's members keep the perks they joined with until their membership ends.")
    end

    # Move up and Move down: the whole list's order, saved at once.
    def reorder
      levels = Current.organization.ticket_membership_levels.index_by { |level| level.id.to_s }
      TicketMembershipLevel.transaction do
        params.fetch(:levels, {}).each_value do |row|
          level = levels[row[:id].to_s] or next
          level.update!(position: row[:position].to_i)
        end
      end
      redirect_to manage_ticket_membership_levels_path, status: :see_other
    end

    def destroy
      level = Current.organization.ticket_membership_levels.find(params[:id])
      if level.memberships.exists?
        level.update!(status: "closed")
        redirect_to manage_ticket_membership_levels_path, notice: "#{level.name} has members, so it's closed and not removed.", status: :see_other
      else
        level.destroy!
        redirect_to manage_ticket_membership_levels_path, notice: "#{level.name} removed.", status: :see_other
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

    # The window, saved: the level, then its own perks (checked off from
    # the Perks list, and any written in the window), which replace the
    # ones it had.
    def save_level(level, notice)
      raw = params.require(:ticket_membership_level)
      org = Current.organization
      TicketMembershipLevel.transaction do
        level.update!(level_attributes(raw))
        perks = org.ticket_membership_perks.where(id: Array(raw[:perk_ids]).compact_blank).to_a
        position = org.ticket_membership_perks.maximum(:position) || 0
        Array(raw[:new_perks]).map { |name| name.to_s.squish }.compact_blank.each do |name|
          perks << (org.ticket_membership_perks.find_by("LOWER(name) = ?", name.downcase) ||
                    org.ticket_membership_perks.create!(name: name, position: (position += 1)))
        end
        level.level_perks.where.not(ticket_membership_perk_id: perks.map(&:id)).destroy_all
        (perks.uniq - level.own_perks.reload.to_a).each { |perk| level.level_perks.create!(perk: perk) }
        level.sync_extras!
      end
      redirect_to manage_ticket_membership_levels_path, notice: notice, status: :see_other
    rescue ActiveRecord::RecordInvalid => e
      redirect_to manage_ticket_membership_levels_path, alert: e.record.errors.full_messages.to_sentence, status: :see_other
    end

    # A number behind a box that isn't checked is none. How its members can
    # pay is only in the window when Ticketing settings allows it, so a
    # choice that isn't sent stays as it was.
    def level_attributes(raw)
      on = ->(key) { raw[key].to_s == "1" }
      attrs = {
        name: raw[:name].to_s.squish, status: raw[:status].presence || "draft", price_cents: dollars(raw[:price]),
        period_months: raw[:period_months].presence&.to_i || 12,
        discount_percent: on.call(:discount_on) ? raw[:discount_percent].to_i : 0,
        presale_days: on.call(:presale_on) ? raw[:presale_days].to_i : 0,
        certificate_cents: on.call(:certificate_on) ? dollars(raw[:certificate]).clamp(0, 50_000) : 0,
        guest_tickets: on.call(:guest_on) ? raw[:guest_tickets].to_i.clamp(0, 20) : 0,
        free_exchanges: on.call(:free_exchanges), better_seats: on.call(:better_seats), section_upgrade: on.call(:section_upgrade),
        description: raw[:description].to_s.strip.presence
      }
      attrs[:renews_on_card] = on.call(:renews_on_card) if raw.key?(:renews_on_card)
      attrs[:pays_monthly] = on.call(:pays_monthly) if raw.key?(:pays_monthly)
      attrs
    end

    def dollars(value) = (value.to_s.delete("$, ").to_f * 100).round
  end
end
