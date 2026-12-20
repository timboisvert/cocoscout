# frozen_string_literal: true

module Manage
  # A season (a TicketPass of kind "subscription"; Tim, 2026-12-09, the
  # redrawn season page): its grid of productions by series, each cell a
  # date; its price for each zone; how subscribers get their dates; and its
  # renewal board, where last season's subscribers are invited, reminded,
  # and given other seats when they request them. The page itself is
  # Manage::TicketPassesController#show.
  class TicketSeasonsController < Manage::TicketingBaseController
    before_action :set_pass, except: :create
    before_action :set_subscriber, only: %i[find_seats move_seats not_renewing]

    def create
      name = params[:name].to_s.squish
      return redirect_to(manage_ticket_programs_path, alert: "Give the season a name.") if name.blank?

      pass = Current.organization.ticket_passes.new(name: name, kind: "subscription", status: "draft", price_cents: 0)
      if pass.save
        redirect_to manage_ticket_pass_path(pass), notice: "#{pass.name} is ready to set up."
      else
        redirect_to manage_ticket_programs_path, alert: pass.errors.full_messages.to_sentence
      end
    end

    # Whichever part of the season the form holds: its name and words, its
    # prices by zone, how subscribers get their dates, what it renews, or
    # whether it is on sale.
    def update
      changes = {}
      changes[:name] = params[:name].to_s.squish if params.key?(:name)
      changes[:description] = params[:description].presence if params.key?(:description)
      changes[:max_per_order] = params[:max_per_order].presence if params.key?(:max_per_order)
      changes[:sales_end_at] = params[:sales_end_at].presence if params.key?(:sales_end_at)
      changes[:renews_from_id] = Current.organization.ticket_passes.where(kind: "subscription").where.not(id: @pass.id).find_by(id: params[:renews_from_id])&.id if params.key?(:renews_from_id)
      changes[:wide_image] = params[:wide_image] if params[:wide_image].present?
      if params.key?(:zone_prices)
        changes[:zone_prices] = params[:zone_prices].to_unsafe_h.each_with_object({}) do |(name, dollars), prices|
          cents = dollars_to_cents(dollars)
          prices[name.to_s.squish.first(80)] = cents if cents&.positive?
        end
      end
      if params.key?(:sold_as)
        sold = Array(params[:sold_as]) & %w[series choose]
        return back(alert: "A season sells a series, lets subscribers choose their dates, or both.") if sold.empty?

        changes[:subscriber_dates] = sold.size == 2 ? "both" : sold.first
      end
      changes[:status] = params[:status] if params[:status].in?(TicketPass::STATUSES)

      if @pass.update(changes)
        back(notice: changes[:status] == "on_sale" ? "#{@pass.name} is on sale." : "Saved.")
      else
        back(alert: @pass.errors.full_messages.to_sentence)
      end
    end

    def add_series
      series = @pass.series.new(name: params[:name].to_s.squish, position: (@pass.series.maximum(:position) || -1) + 1)
      series.save ? back(notice: "#{series.name} added. Choose its dates.") : back(alert: "Give the series a name.")
    end

    def update_series
      series = @pass.series.find(params[:series_id])
      series.update(name: params[:name].to_s.squish) ? back(notice: "Saved.") : back(alert: "Give the series a name.")
    end

    # A series with subscribers stays: their seats are on its dates.
    def remove_series
      series = @pass.series.find(params[:series_id])
      return back(alert: "#{series.name} has subscribers, so it stays.") if series.subscriptions.where.not(status: %w[pending canceled]).exists?

      series.subscriptions.update_all(ticket_pass_series_id: nil)
      series.destroy!
      back(notice: "#{series.name} removed.")
    end

    def add_production
      production = Current.organization.productions.find(params[:production_id])
      @pass.coverages.find_or_create_by!(production: production)
      back(notice: "#{production.name} added. Choose its date in each series.")
    end

    # A production comes out with its dates, unless subscribers hold tickets to it.
    def remove_production
      production = Current.organization.productions.find(params[:production_id])
      rows = @pass.pass_shows.joins(:ticket_listing).where(ticket_listings: { production_id: production.id })
      if @pass.tickets.where(ticket_listing_id: rows.select(:ticket_listing_id), status: Ticket::SOLD_STATUSES + %w[reserved]).exists?
        return back(alert: "Subscribers hold seats at #{production.name}, so it stays.")
      end

      rows.destroy_all
      @pass.coverages.where(production: production).destroy_all
      back(notice: "#{production.name} removed.")
    end

    # One cell of the grid: this series' date of this production, or none.
    def set_cell
      series = @pass.series.find(params[:series_id])
      production = Current.organization.productions.find(params[:production_id])
      row = series.pass_shows.joins(:ticket_listing).find_by(ticket_listings: { production_id: production.id })
      listing = params[:listing_id].present? ? Current.organization.ticket_listings.where(production_id: production.id).find(params[:listing_id]) : nil
      return back if row&.ticket_listing_id == listing&.id

      if row && @pass.tickets.where(ticket_listing_id: row.ticket_listing_id, status: Ticket::SOLD_STATUSES + %w[reserved]).exists?
        return back(alert: "Subscribers hold seats on that date. Move it from the date's own page, and their tickets move with it.")
      end
      return back(alert: "Another series already has that date.") if listing && @pass.pass_shows.where(ticket_listing_id: listing.id).where.not(id: row&.id).exists?

      TicketPass.transaction do
        row&.destroy!
        if listing
          tier = listing.ticket_tiers.select { |one| one.live? && !one.bundle? && !one.pay_what_you_can? }.min_by { |one| [ one.lower_price? ? 1 : 0, one.position, one.id ] }
          raise ActiveRecord::RecordInvalid.new(@pass.tap { |pass| pass.errors.add(:base, "That date has no ticket types yet.") }) unless tier

          @pass.pass_shows.create!(series: series, ticket_listing: listing, ticket_tier: tier, position: (@pass.pass_shows.maximum(:position) || 0) + 1)
        end
      end
      back
    rescue ActiveRecord::RecordInvalid => e
      back(alert: e.record.errors.full_messages.to_sentence)
    end

    # ---- Renewal ----

    def renewal
      return redirect_to(manage_ticket_pass_path(@pass), alert: "This season doesn't renew another one. Choose which it renews first.") unless @pass.renews_from

      everyone = Ticketing::Subscriptions.invited(@pass).includes(:series, :renewal_series, :seat_holds).order(:buyer_name).to_a
      @numbers = {
        renewed: everyone.select { |sub| sub.status == "renewed" }, waiting: everyone.select { |sub| sub.status == "renewal_open" },
        requested: everyone.select { |sub| sub.status == "renewal_open" && sub.seat_request_open? }, gone: everyone.select { |sub| sub.status == "released" },
        to_invite: everyone.select { |sub| sub.status == "active" }
      }
      @not_invited = @numbers[:to_invite].to_h { |sub| [ sub.id, Ticketing::Subscriptions.not_invited_reason(sub, @pass) ] } if @pass.renewal_closes_at
      @view = params[:show].in?(%w[requested waiting]) ? params[:show] : "everyone"
      @subscribers = case @view
      when "requested" then @numbers[:requested]
      when "waiting" then @numbers[:waiting]
      else everyone
      end
    end

    # Next season opens renewal for last season's subscribers.
    def open_renewal
      closes_at = parse_time(params[:closes_at])
      invited = Ticketing::Subscriptions.open_renewal!(@pass, closes_at: closes_at)
      redirect_to manage_ticket_pass_renewal_board_path(@pass),
                  notice: "Renewal is open: #{helpers.pluralize(invited, 'subscriber')} invited, and their seats are held until #{closes_at.strftime('%B %-d')}."
    rescue Ticketing::Subscriptions::Error => e
      redirect_to manage_ticket_pass_renewal_board_path(@pass), alert: e.message
    end

    def change_close
      closes_at = parse_time(params[:closes_at])
      Ticketing::Subscriptions.change_close!(@pass, closes_at)
      redirect_to manage_ticket_pass_renewal_board_path(@pass), notice: "Renewal now closes on #{closes_at.strftime('%A, %B %-d')}. Held seats stay held until then."
    rescue Ticketing::Subscriptions::Error => e
      redirect_to manage_ticket_pass_renewal_board_path(@pass), alert: e.message
    end

    # A reminder to everyone who has not renewed is previewed first: who
    # gets it, and the email itself.
    def remind_preview
      @recipients = Ticketing::Subscriptions.to_remind(@pass)
      @sample = @recipients.first && TicketSubscriptionMailer.renewal(@recipients.first)
    end

    def remind
      sent = Ticketing::Subscriptions.remind!(@pass)
      redirect_to manage_ticket_pass_renewal_board_path(@pass), notice: "Reminder sent to #{helpers.pluralize(sent, 'subscriber')}."
    end

    # "Find seats": the new season's map for one subscriber's series, with
    # the seats free on every date and their own in pink.
    def find_seats
      @all_series = @pass.series.to_a
      @series = @all_series.find { |series| series.id == params[:series_id].to_i } || @subscriber.renewal_series || @all_series.first
      @payload = Ticketing::Subscriptions.renewal_payload(@subscriber, @series)
    end

    def move_seats
      series = @pass.series.find(params[:series_id])
      Ticketing::Subscriptions.move_renewal!(@subscriber, series: series, seat_ids: params[:seat_ids], by: Current.user)
      Ticketing::SubscriptionNotices.retract(@subscriber)
      redirect_to manage_ticket_pass_renewal_board_path(@pass),
                  notice: "#{subscriber_name} now holds #{@subscriber.seat_labels.to_sentence} in #{series.name}, and has been emailed."
    rescue Ticketing::Subscriptions::Error => e
      redirect_to manage_ticket_pass_renewal_seats_path(@pass, @subscriber.token, series_id: params[:series_id]), alert: e.message
    end

    def not_renewing
      Ticketing::Subscriptions.not_renewing!(@subscriber)
      Ticketing::SubscriptionNotices.retract(@subscriber)
      redirect_to manage_ticket_pass_renewal_board_path(@pass), notice: "#{subscriber_name} is not renewing. Their seats are on sale."
    rescue Ticketing::Subscriptions::Error => e
      redirect_to manage_ticket_pass_renewal_board_path(@pass), alert: e.message
    end

    private

    # Scoped to the organization, and only ever a season.
    def set_pass
      @pass = Current.organization.ticket_passes.where(kind: "subscription").find(params[:id])
    end

    # One of last season's subscribers whose renewal is open for this season.
    def set_subscriber
      @subscriber = Ticketing::Subscriptions.invited(@pass).find_by!(token: params[:token].to_s)
    end

    def subscriber_name = @subscriber.buyer_name.presence || @subscriber.buyer_email.presence || "The subscriber"

    def back(**flash)
      redirect_to manage_ticket_pass_path(@pass), status: :see_other, **flash
    end

    def parse_time(text)
      Time.zone.parse(text.to_s)
    rescue ArgumentError
      nil
    end

    def dollars_to_cents(text)
      cleaned = text.to_s.delete("$,").strip
      cleaned.empty? ? nil : (BigDecimal(cleaned) * 100).round.to_i
    rescue ArgumentError
      nil
    end
  end
end
