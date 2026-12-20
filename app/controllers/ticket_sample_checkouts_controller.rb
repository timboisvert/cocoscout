# frozen_string_literal: true

# The sample checkout page a test key's checkout link opens
# (Api::SampleCheckout). It shows what the buyer would see: the date, the
# tickets, and every cent, priced by the real checkout inside a change that
# is then undone, so no seats are held and nothing is saved. Paying is a
# button that charges nothing and says what a real payment would do next.
class TicketSampleCheckoutsController < ApplicationController
  include TicketingEmbeddable

  allow_unauthenticated_access
  before_action :set_sample

  def show; end

  def done; end

  private

  def set_sample
    data = Api::SampleCheckout.read(params[:token])
    @listing = data && TicketListing.includes(:organization, show: %i[location location_space]).find_by(id: data["l"])
    raise ActiveRecord::RecordNotFound unless @listing

    @ticketing_profile = TicketingProfile.for(@listing.organization)
    @page_colors = with_embed_colors(PageColors.for(@ticketing_profile, @listing.production_ticketing, @listing))
    use_time_zone_of(@listing.organization)
    price(data)
  end

  # The real checkout, tried and undone: its lines and its total.
  def price(data)
    Api::TestMode.dry_run do
      order = TicketCheckout.start!(listing: @listing, quantities: data["q"], code: data["c"], channel: "api", amount_cents: data["a"])
      @lines = helpers.checkout_summary_lines(order)
      @total_cents = (order.ticket_purchase || order).total_cents
    end
  rescue TicketCheckout::Error => e
    @problem = e.message
  end
end
