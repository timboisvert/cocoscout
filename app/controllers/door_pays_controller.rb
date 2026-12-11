# frozen_string_literal: true

# The pay link a phone working the door makes with no connection (DoorPay),
# opened on the buyer's own phone: it starts their checkout, or after they
# pay, shows their order. No sign-in: the signature is the key.
class DoorPaysController < ApplicationController
  allow_unauthenticated_access

  def show
    @listing = TicketListing.includes(:organization, :show).find_by(id: params[:listing_id])
    pay = @listing && DoorPay.new(@listing, params)
    return problem("This code wasn't made by CocoScout. Ask the box office for a new one.") unless pay&.signed?

    use_time_zone_of(@listing.organization)
    return problem("This code is for a night that's over.") unless pay.current?

    order = pay.order!(client_ip: request.remote_ip)
    redirect_to order.paid? ? tickets_order_path(token: order.token) : tickets_checkout_path(token: order.token)
  rescue DoorPay::Invalid, TicketCheckout::Error, Ticketing::Donations::Error => e
    problem(e.message)
  end

  private

  def problem(message)
    @message = message
    render :show, status: :unprocessable_content
  end
end
