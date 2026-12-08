# frozen_string_literal: true

# A donation's own page (/tickets/donation/<token>): the thank-you, and the
# receipt a donor can come back to. Where a donation by itself lands once
# it is given, and what the door's receipt code opens after a tap. Only the
# secret token gets it.
class TicketDonationsController < ApplicationController
  include TicketingEmbeddable

  allow_unauthenticated_access

  def show
    @donation = TicketDonation.find_by!(token: params[:token].to_s)
    @organization = @donation.organization
    @ticketing_profile = TicketingProfile.for(@organization)
    @page_colors = with_embed_colors(PageColors.for(@ticketing_profile, @donation.ticket_listing&.production_ticketing, @donation.ticket_listing))
    use_time_zone_of(@organization)
    @tax = @donation.tax_receipt? ? @organization.tax_setting : nil
  end
end
