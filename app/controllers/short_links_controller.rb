# frozen_string_literal: true

# cocoscout.com/t/CODE: the short link. Counts the visit, remembers which link
# brought the visitor (the cs_via cookie, read when an order starts), and
# sends them wherever the code points today. /t/CODE/oct-10 preselects a date
# on a production's page. embed.js's link view opens a short link over the
# organization's own page with ?embed=1, which rides along, as does a
# discount code (as ?promo=, since this address's own code is the link's),
# a widget's page colors, and sheet=1 (the checkout sheet).
class ShortLinksController < ApplicationController
  allow_unauthenticated_access
  layout "storefront"

  COOKIE = "cs_via"
  BOT_AGENTS = /bot|crawl|spider|slurp|facebookexternalhit|preview|fetch|curl|wget|headless/i

  def show
    link = ShortLink.lookup(params[:code])
    return render(:gone, status: :not_found) if link.nil? || link.target.nil?

    link.record_click! unless request.head? || request.user_agent.to_s.match?(BOT_AGENTS)
    cookies[COOKIE] = { value: link.code, expires: 30.days.from_now, httponly: true, same_site: :lax }
    redirect_to destination(link), status: :found
  end

  private

  def destination(link)
    path = link.destination_path(params[:date])
    return path unless params[:embed] == "1"

    # The redirect itself is framed too, on any site, as the embed pages are.
    response.headers.delete("X-Frame-Options")
    response.headers["Content-Security-Policy"] = "frame-ancestors *"
    uri = URI.parse(path)
    query = Rack::Utils.parse_query(uri.query.to_s).merge("embed" => "1")
    query["code"] = params[:promo].to_s if params[:promo].present?
    query["sheet"] = "1" if params[:sheet] == "1"
    PageColors::FIELDS.each_key { |key| query["#{key}_color"] = params[:"#{key}_color"].to_s if params[:"#{key}_color"].present? }
    uri.query = query.to_query
    uri.to_s
  end
end
