# frozen_string_literal: true

class HomeController < ApplicationController
  include SignupTracking

  allow_unauthenticated_access

  # The app doesn't carry the marketing site: App Review rejects an app that
  # shows a website (and these pages sell Pro). Links to them open in Safari
  # (path-configuration.json); a redirect here lands on My, or the app's welcome screen.
  before_action :keep_out_of_the_app, only: %i[new_landing new_performers new_producers who_its_for audience pricing ticketing app]

  # Use the public facing layout
  layout "home"

  # The home page: the platform, for anyone.
  def new_landing; end

  # These two addresses are audience pages: entertainers and independent
  # show producers (MarketingAudiences::PAGES).
  def new_performers
    audience_page("entertainers")
  end

  def new_producers
    audience_page("independent-show-producers")
  end

  # Every audience on one page, and a page written for each of them at
  # /for/:audience. The two with an older address are sent to it.
  def who_its_for; end

  def audience
    @slug = params[:audience].to_s
    @view = MarketingAudiences.page(@slug) or raise ActionController::RoutingError, "Not Found"
    redirect_to send(@view[:route]), status: :moved_permanently if @view[:route]
  end

  # Free vs. Pro plan comparison
  def pricing; end

  # Everything ticketing does, on a page of its own.
  def ticketing; end

  # cocoscout.com/app. A phone is sent straight to its own store, so nobody
  # on a phone ever sees two badges; everyone else gets the page with both
  # badges and a QR code that scans to this same address.
  def app
    platform = AppStores.platform(request.user_agent)
    return redirect_to AppStores.url(platform), allow_other_host: true if platform

    @app_url = get_the_app_url
  end

  private

  def audience_page(slug)
    @slug = slug
    @view = MarketingAudiences.page(slug)
    render :audience
  end

  def keep_out_of_the_app
    redirect_to(authenticated? ? my_dashboard_path : welcome_path) if turbo_native_app?
  end
end
