# frozen_string_literal: true

# A subscriber's own page (/tickets/my-subscription/<token>, from the
# welcome email): their seats, the dates with their tickets, and Renew when
# next season's pass has opened renewal for them.
class TicketSubscriptionsController < ApplicationController
  include TicketingEmbeddable

  allow_unauthenticated_access
  skip_forgery_protection only: %i[renew request_seats take]

  before_action :set_subscription

  def show
    @orders = @subscription.orders.select { |o| o.status == "paid" }.sort_by { |o| o.ticket_listing.show.date_and_time }
    @renewal = TicketSubscription.where.not(status: %w[pending canceled]).find_by(renewed_from_id: @subscription.id)
    @choices = Ticketing::Subscriptions.choices(@subscription) if @subscription.chooses_dates? && @subscription.ticket_pass_holding
  end

  def renew
    raise ActiveRecord::RecordNotFound unless @subscription.renewable?

    pass = @subscription.renewal_pass
    if @subscription.chooses_dates?
      purchase = Ticketing::Subscriptions.start_choice!(pass: pass, zone: @subscription.zone_name, quantity: @subscription.quantity, renewing: @subscription)
      return redirect_to(tickets_pass_purchase_path(token: purchase.token, **embed_params))
    end
    order = TicketCheckout.start_pass!(pass: pass, series: @subscription.renewal_series, quantity: @subscription.quantity, renewing: @subscription,
                                       client_ip: request.remote_ip, referrer: request.referer)
    redirect_to tickets_checkout_path(token: order.token, **embed_params)
  rescue TicketCheckout::Error, Ticketing::Subscriptions::Error => e
    redirect_to tickets_subscription_path(token: @subscription.token, **embed_params), alert: e.message
  end

  # "Request different seats": a short note to the box office. The held
  # seats stay held while it is answered.
  def request_seats
    Ticketing::Subscriptions.request_seats!(@subscription, params[:note])
    Ticketing::SubscriptionNotices.seat_request(@subscription)
    redirect_to tickets_subscription_path(token: @subscription.token, **embed_params), notice: "Your request is with the box office. Your seats stay held while they answer."
  rescue Ticketing::Subscriptions::Error => e
    redirect_to tickets_subscription_path(token: @subscription.token, **embed_params), alert: e.message
  end

  # A subscriber who chooses their dates: one date, and its map.
  def choose
    raise ActiveRecord::RecordNotFound unless @subscription.chooses_dates?

    @listing = @organization.ticket_listings.find(params[:listing_id])
    @payload = Ticketing::Subscriptions.choice_payload(@subscription, @listing)
  end

  def take
    raise ActiveRecord::RecordNotFound unless @subscription.chooses_dates?

    listing = @organization.ticket_listings.find(params[:listing_id])
    Ticketing::Subscriptions.choose!(@subscription, listing: listing, seat_ids: params[:seat_ids])
    redirect_to tickets_subscription_path(token: @subscription.token, **embed_params), notice: "You're in for #{listing.display_title}. Your tickets are on their way by email."
  rescue Ticketing::Subscriptions::Error => e
    redirect_to tickets_subscription_choose_path(token: @subscription.token, listing_id: params[:listing_id], **embed_params), alert: e.message
  end

  private

  def set_subscription
    @subscription = TicketSubscription.includes(:organization, :ticket_pass).find_by!(token: params[:token].to_s)
    raise ActiveRecord::RecordNotFound if @subscription.status == "pending"

    @pass = @subscription.ticket_pass
    @organization = @subscription.organization
    @ticketing_profile = TicketingProfile.for(@organization)
  end
end
