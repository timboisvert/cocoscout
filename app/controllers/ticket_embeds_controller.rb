# frozen_string_literal: true

# /tickets/embed.js — the one script a theater puts on its own website to sell
# tickets there:
#
#   <div data-cocoscout-tickets="starsandgarters" data-event="thehollyproblem"></div>
#   <script src="https://cocoscout.com/tickets/embed.js" async></script>
#
# Each such element becomes one of seven views (data-view), smallest first
# (Tim, 2026-11-30): link (the site's own link opens checkout over the page),
# button, single (the default: one date, the next on sale unless data-date
# names one, with a button; "next" works too), dates (a short
# list, a button on each), tickets (one date's ticket types in a frame),
# full (the date rail and tickets in a frame; once "card", which still
# works), and box-office (every show, in a frame). The first four are drawn
# in the site's own page from #feed, so they take its font; every button
# opens checkout over the page (or in a new tab, with data-checkout="page").
# The page hears cocoscout:paid and cocoscout:closed, and
# CocoScout.checkout(token) opens a checkout made with the API (plan:
# ~/.claude/plans/cocoscout-api.md).
class TicketEmbedsController < ApplicationController
  allow_unauthenticated_access
  # Rails refuses JavaScript requested by another site's <script> tag (its
  # cross-origin script protection). Being loaded by other sites is this
  # script's whole job, and it carries nothing private.
  skip_forgery_protection

  # Five minutes, not an hour: a browser that kept the old script went on
  # opening the old checkout for an hour after a deploy (Tim, 2026-11-30).
  def script
    expires_in 5.minutes, public: true
    render template: "ticket_embeds/script", formats: :js, content_type: "text/javascript", layout: false
  end

  # GET /tickets/embed/:org/:event.json: a show's upcoming dates for the
  # in-page views (TicketEmbedFeed). Any site may read it; it holds only what
  # the ticket page shows, and a minute old is new enough.
  def feed
    response.headers["Access-Control-Allow-Origin"] = "*"
    feed = Rails.cache.fetch([ "ticket-embed-feed", params[:org].to_s.downcase, params[:event].to_s ], expires_in: 1.minute, skip_nil: true) do
      profile, = TicketingProfile.at_address(params[:org])
      TicketEmbedFeed.find(profile, params[:event])&.as_json
    end
    return head(:not_found) unless feed

    expires_in 1.minute, public: true
    render json: feed
  end

  # GET /tickets/embed/:org/:event/about.json: the show's name, tagline,
  # description and poster (TicketEmbedFeed#about), for the organization's own
  # website to show. Read fresh every time: a website rebuilding itself because
  # the description just changed (production.changed) must get the new one.
  def about
    response.headers["Access-Control-Allow-Origin"] = "*"
    profile, = TicketingProfile.at_address(params[:org])
    about = TicketEmbedFeed.find(profile, params[:event])&.about
    return head(:not_found) unless about

    response.headers["Cache-Control"] = "no-store"
    render json: about
  end

  # GET /tickets/embed/:org.json: every show the box office has announced, as
  # #about gives each, in one answer (TicketEmbedFeed.all_about). A website
  # that lists forty shows reads this once instead of asking about each show
  # (Tim, 2026-11-30: "Isn't there a way for it to make few requests, instead
  # of 68?"). Fresh every time, like #about.
  def about_all
    response.headers["Access-Control-Allow-Origin"] = "*"
    profile, = TicketingProfile.at_address(params[:org])
    shows = TicketEmbedFeed.all_about(profile)
    return head(:not_found) unless shows

    response.headers["Cache-Control"] = "no-store"
    render json: { shows: shows }
  end
end
