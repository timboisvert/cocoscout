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
    helper_method :embed?, :sheet?, :embed_params, :embed_color_params
  end

  private

  def embed?
    params[:embed] == "1"
  end

  # The checkout sheet: what a ticket button on the organization's page
  # opens over it (embed.js; Tim, 2026-11-30). One date's ticket types under
  # a line naming the show and the date, then buyer details and payment, all
  # in the widget's page colors, with no white boxes inside the sheet.
  def sheet?
    embed? && params[:sheet] == "1"
  end

  # card: a ticket card on the organization's page (data-view="card"). Its
  # Continue opens checkout over that page (embed.js), so the card's frame
  # hands the checkout to the page and goes back to being the card. sheet:
  # the checkout sheet, kept on every step through to the tickets.
  def embed_params
    return {} unless embed?

    params = { embed: "1" }
    params[:card] = "1" if self.params[:card] == "1"
    params[:sheet] = "1" if sheet?
    params.merge(embed_color_params)
  end

  # The page colors a widget names (embed.js data-background-color,
  # data-button-color, data-heading-color, data-text-color; Tim, 2026-11-30)
  # as ?background_color=, and so on: six-digit hex, with or without #;
  # anything else is left out. They ride along with embed mode, so the
  # whole purchase wears them.
  def embed_color_params
    return {} unless embed?

    PageColors::FIELDS.keys.each_with_object({}) do |key, colors|
      hex = PageColors.normalize(params[:"#{key}_color"])
      colors[:"#{key}_color"] = hex if hex&.match?(PageColors::HEX)
    end
  end

  # The page's colors with the widget's on top: the widget's, then the
  # date's, the production's, the box office's, and the standard ones.
  def with_embed_colors(colors)
    overrides = embed_color_params.transform_keys { |name| name.to_s.delete_suffix("_color").to_sym }
    overrides.empty? ? colors : colors.with(**overrides)
  end

  def allow_framing
    response.headers.delete("X-Frame-Options")
    response.headers["Content-Security-Policy"] = "frame-ancestors *"
  end
end
