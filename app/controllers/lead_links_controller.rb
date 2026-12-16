# frozen_string_literal: true

# A lead's own sign-up link, in a sales email: it knows who they are and
# carries their free months, so there is no code to type. On the sales
# domain, with its button going to cocoscout.com.
class LeadLinksController < ApplicationController
  allow_unauthenticated_access
  layout "storefront"

  def show
    response.headers["X-Robots-Tag"] = "noindex"
    @storefront_brand = "CocoScout"
    @storefront_sold_line = ""
    @lead = Lead.find_by(token: params[:token].to_s)
    return redirect_to(Sales::Settings.main_site, allow_other_host: true) if @lead.nil?

    @offer = Sales::Offer.for(@lead)
    @offer = nil unless @offer.open? && @lead.offer_started_at.nil?
    @signup_url = Sales::Settings.main_site("/signup?#{{ intent: 'producer', lead: @lead.token }.to_query}")
  end
end
