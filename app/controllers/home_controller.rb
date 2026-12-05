# frozen_string_literal: true

class HomeController < ApplicationController
  include SignupTracking

  allow_unauthenticated_access

  # The app doesn't carry the marketing site: App Review rejects an app that
  # shows a website (and these pages sell Pro). Links to them open in Safari
  # (path-configuration.json); a redirect here lands on My, or the app's welcome screen.
  before_action :keep_out_of_the_app, only: %i[new_landing new_performers new_producers who_its_for audience pricing app]

  # The redesigned marketing site is live under /new while it is reviewed
  # (Tim, 2026-12-05), and the site at / stays as it is. The redesign's
  # templates sit in app/views/new_site under the names of the ones they
  # will replace, and a /new request finds them first. Inside it, the
  # marketing links stay under /new (MarketingHelper). Search engines are
  # told to leave it alone.
  # To launch it: move app/views/new_site over app/views, delete the /new
  # scope in the routes and MarketingHelper's path overrides, and merge
  # spec/requests/marketing_new_site_spec.rb into marketing_spec.rb.
  before_action :show_the_new_site, if: :new_site?

  # Use the public facing layout
  layout "home"

  # Producer-first repositioning preview (three tiers) — /new
  def new_landing; end

  # On the new site these two addresses are audience pages: independent
  # show producers and entertainers (MarketingAudiences::PAGES).
  def new_performers
    audience_page("entertainers") if new_site?
  end

  def new_producers
    audience_page("independent-show-producers") if new_site?
  end

  # The new site only: every audience on one page, and a page written for
  # each of them at /new/for/:audience.
  def who_its_for; end

  def audience
    @slug = params[:audience].to_s
    @view = MarketingAudiences.page(@slug) or raise ActionController::RoutingError, "Not Found"
    redirect_to send(:"preview_#{@view[:route]}"), status: :moved_permanently if @view[:route]
  end

  # Free vs. Pro plan comparison
  def pricing; end

  # cocoscout.com/app. A phone is sent straight to its own store, so nobody
  # on a phone ever sees two badges; everyone else gets the page with both
  # badges and a QR code that scans to this same address.
  def app
    platform = AppStores.platform(request.user_agent)
    return redirect_to AppStores.url(platform), allow_other_host: true if platform

    @app_url = get_the_app_url
  end

  private

  def new_site? = request.path.match?(%r{\A/new(/|\z)})

  def show_the_new_site
    prepend_view_path Rails.root.join("app/views/new_site")
    response.set_header("X-Robots-Tag", "noindex")
  end

  def audience_page(slug)
    @slug = slug
    @view = MarketingAudiences.page(slug)
    render :audience
  end

  def keep_out_of_the_app
    redirect_to(authenticated? ? my_dashboard_path : welcome_path) if turbo_native_app?
  end
end
