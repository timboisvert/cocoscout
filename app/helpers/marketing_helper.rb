# frozen_string_literal: true

# The public marketing pages.
module MarketingHelper
  # The redesigned site is under /new while it is reviewed (HomeController).
  def new_site? = request.path.match?(%r{\A/new(/|\z)})

  # On a /new page, the links between marketing pages stay under /new: the
  # home page is /new, pricing is /new/pricing, and so on. Anywhere else
  # these are the ordinary route helpers. Deleted when the new site launches.
  %i[root pricing producers performers who_its_for audience].each do |name|
    define_method(:"#{name}_path") do |*args, **options|
      new_site? ? public_send(:"preview_#{name}_path", *args, **options) : super(*args, **options)
    end
  end

  # Where an audience's page lives: /for/<slug>, or the older address two of
  # them keep (MarketingAudiences::PAGES, :route).
  def audience_page_path(slug)
    route = MarketingAudiences.page(slug)&.dig(:route)
    route ? send(route) : audience_path(slug)
  end
end
