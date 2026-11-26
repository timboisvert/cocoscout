# frozen_string_literal: true

# Lets the public ticketing pages run inside a theater's own website (the
# /tickets/embed.js widget). In embed mode (?embed=1, kept on every link, form and
# redirect through to the buyer's tickets) a page uses the bare embed layout
# and may be framed by any site. Outside embed mode nothing changes: Rails'
# usual same-origin framing rule stands.
module TicketingEmbeddable
  extend ActiveSupport::Concern

  included do
    layout -> { embed? ? "ticketing_embed" : "storefront" }
    after_action :allow_framing, if: :embed?
    helper_method :embed?, :embed_params
  end

  private

  def embed?
    params[:embed] == "1"
  end

  # card: a ticket card on the organization's page (data-view="card"). Its
  # Continue opens checkout over that page (embed.js), so the card's frame
  # hands the checkout to the page and goes back to being the card.
  def embed_params
    return {} unless embed?

    params[:card] == "1" ? { embed: "1", card: "1" } : { embed: "1" }
  end

  def allow_framing
    response.headers.delete("X-Frame-Options")
    response.headers["Content-Security-Policy"] = "frame-ancestors *"
  end
end
