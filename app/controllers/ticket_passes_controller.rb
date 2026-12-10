# frozen_string_literal: true

# A pass's public page (/tickets/<org>/passes/<slug>): the shows in it, its
# all-in price against buying them separately, and a stepper. Continuing
# holds a seat at every show (TicketCheckout.start_pass!) and opens the usual
# checkout. Box office rules apply: the theater's ticketing must be on, or
# the viewer a superadmin previewing.
class TicketPassesController < TicketsController
  # Like the show pages' checkout: the embed can't carry our session.
  skip_forgery_protection only: :checkout

  def show
    @pass = find_pass
    return render(:credits) if @pass.credit_kind?
    return season if @pass.subscription?

    @rows = @pass.rows
    @selling = @pass.selling?(Time.current, @rows)
    @remaining = @pass.remaining(@rows)
  end

  def checkout
    if params[:website].present?
      Rails.logger.warn("[TicketPasses] honeypot tripped on start ip=#{request.remote_ip}")
      return redirect_to(tickets_pass_path(org: params[:org], pass: params[:pass], **embed_params))
    end

    pass = find_pass
    if pass.credit_kind?
      purchase = TicketPassCredits.start!(pass: pass, quantity: params[:quantity])
      return redirect_to(tickets_pass_purchase_path(token: purchase.token, **embed_params))
    end

    # A season's "They choose" subscription: paid now, dates and seats picked later.
    if pass.subscription? && params[:choose].present?
      purchase = Ticketing::Subscriptions.start_choice!(pass: pass, zone: params[:zone], quantity: params[:quantity])
      return redirect_to(tickets_pass_purchase_path(token: purchase.token, **embed_params))
    end

    seat_ids = Array(params[:seat_ids]).map(&:to_i).reject(&:zero?).uniq
    quantity = pass.subscription? && seat_ids.any? ? seat_ids.size : params[:quantity]
    series = pass.subscription? ? pass.series.find_by(id: params[:series_id]) : nil
    order = TicketCheckout.start_pass!(pass: pass, quantity: quantity, client_ip: request.remote_ip,
                                       referrer: request.referer, via: cookies[ShortLinksController::COOKIE],
                                       campaign: cookies[TicketsController::CAMPAIGN_COOKIE], seats: seat_ids.presence, series: series)
    redirect_to tickets_checkout_path(token: order.token, **embed_params)
  rescue TicketCheckout::Error, TicketPassCredits::Error, Ticketing::Subscriptions::Error => e
    redirect_to tickets_pass_path(org: params[:org], pass: params[:pass], series: params[:series_id].presence, **embed_params), alert: e.message
  end

  private

  # A season's page: one series at a time (its dates and its map), and the
  # subscription whose buyers choose their own dates.
  def season
    @all_series = @pass.sells_series? ? @pass.series.includes(:pass_shows).select { |series| series.pass_shows.size >= 2 } : []
    @series = @all_series.find { |series| series.id == params[:series].to_i } || @all_series.first
    @rows = @series ? @series.rows : []
    @selling = @series.present? && @pass.selling?(Time.current, @rows)
    @seat_payload = Ticketing::Subscriptions.payload(@pass, @rows) if @selling
    @choice_selling = @pass.status == "on_sale" && @pass.sells_choice? && @pass.zone_priced? &&
                      (@pass.sales_end_at.nil? || Time.current < @pass.sales_end_at)
    render :season
  end

  # A draft is only for a superadmin checking it.
  def find_pass
    pass = @organization.ticket_passes.find_by!(slug: params[:pass].to_s)
    raise ActiveRecord::RecordNotFound if pass.status == "draft" && !preview_viewer?(@organization)

    pass
  end
end
