# frozen_string_literal: true

# The public marketing pages.
module MarketingHelper
  # Where an audience's page lives: /for/<slug>, or the older address two of
  # them keep (MarketingAudiences::PAGES, :route).
  def audience_link(slug)
    route = MarketingAudiences.page(slug)&.dig(:route)
    route ? send(route) : audience_path(slug)
  end
end
