# frozen_string_literal: true

# What embed.js's in-page widgets draw from (data-view button, next, and
# dates; plan: ~/.claude/plans/cocoscout-api.md): one show's upcoming dates
# on sale, each with its time, its short key (dec-12, as short links and
# data-date write it), and whether it's sold out. Served public and
# CORS-open at /tickets/embed/:org/:event.json, so it carries nothing a
# ticket page doesn't already show: no prices, no seat counts, no buyers,
# and the page colors the in-page widgets start from. #about is the show's
# words and poster, for a website that shows them itself, and .all_about is
# that for every show at once.
#
# event is the show's page address (its production's ticket page key) or
# one date's address (a listing slug), which then comes back as selected.
class TicketEmbedFeed
  # Enough for any list a widget draws; count still says how many there are.
  MAX_DATES = 60

  def self.find(profile, event)
    return nil unless profile&.enabled?

    organization = profile.organization
    chosen = organization.ticket_listings.find_by(slug: event.to_s)
    chosen = nil if chosen && chosen.status == "draft"
    key = event.to_s.downcase
    production = chosen&.production || ProductionTicketing.production_at(organization, key) ||
                 organization.productions.find_by(public_key: key) || ProductionTicketing.production_once_at(organization, key)
    production ? new(profile, production, chosen) : nil
  end

  # /tickets/embed/:org.json: #about for every production the box office has
  # announced, by name, each with the codes of the short links that lead to
  # it (link_codes: the code a link shows today and the ones it had before),
  # so a website that only knows cocoscout.com/t/CODE finds its show without
  # following the link. Nil when the box office isn't open.
  def self.all_about(profile)
    return nil unless profile&.enabled?

    organization = profile.organization
    ids = organization.ticket_listings.where.not(status: "draft").distinct.pluck(:production_id)
    codes = Hash.new { |by_production, id| by_production[id] = [] }
    ShortLink.live.where(target_type: "Production", target_id: ids).order(:id).each do |link|
      codes[link.target_id].concat([ link.code, *Array(link.past_codes) ])
    end
    dates = upcoming(organization.ticket_listings.where(production_id: ids)).group_by(&:production_id)
    organization.productions.where(id: ids).with_rich_text_description
                .includes(:production_ticketing, posters: { image_attachment: :blob }).order(:name, :id).map do |production|
      new(profile, production).about(announced: true, listings: dates[production.id] || []).merge(link_codes: codes[production.id].uniq)
    end
  end

  # The dates a website shows: announced, not canceled, today's and later,
  # soonest first, with what #date_entry reads already loaded.
  def self.upcoming(listings)
    listings.where.not(status: %w[draft canceled]).joins(:show).where(shows: { canceled: false })
            .where("shows.date_and_time >= ?", Time.current.beginning_of_day)
            .includes(show: [ :rich_text_description, { poster_attachment: :blob } ]).order("shows.date_and_time").to_a
  end

  attr_reader :profile, :production, :chosen

  def initialize(profile, production, chosen = nil)
    @profile = profile
    @production = production
    @chosen = chosen
  end

  # Dates whose tickets sell online right now, soonest first. A sold-out
  # date stays in (the widgets say it's sold out); a date not on sale yet,
  # paused, or door only doesn't.
  def listings
    @listings ||= profile.organization.ticket_listings
                         .where(production_id: production.id, status: "on_sale")
                         .joins(:show).where(shows: { canceled: false })
                         .where("shows.date_and_time > ?", Time.current)
                         .includes(:ticket_tiers, :show)
                         .order("shows.date_and_time").to_a
                         .select(&:selling?)
  end

  def as_json(*)
    Time.use_zone(profile.organization.time_zone.presence || TimeZones.default) do
      colors = PageColors.for(profile, production.production_ticketing)
      {
        title: production.production_ticketing&.title.presence || production.name,
        page: production.ticket_page_key,
        selected: chosen&.slug,
        count: listings.size,
        # The page colors from the settings: the widgets start from them
        # (the button always; the rest once the organization sets any).
        colors: colors.to_h.merge(button_text: colors.button_ink, standard: colors.standard?),
        dates: listings.first(MAX_DATES).map { |listing| date(listing) }
      }
    end
  end

  # /tickets/embed/:org/:event/about.json: how the production reads on its
  # ticket page (its name, tagline, description and poster), and how each
  # coming date reads (dates), for the organization's own website
  # to show the same (Tim, 2026-11-30). Nil until
  # the production has had a date on its box office: a show nobody has
  # announced isn't described to whoever guesses its address.
  def about(announced: announced?, listings: nil)
    return nil unless announced

    Time.use_zone(profile.organization.time_zone.presence || TimeZones.default) do
      listings ||= self.class.upcoming(profile.organization.ticket_listings.where(production_id: production.id))
      {
        title: production.production_ticketing&.title.presence || production.name,
        page: production.ticket_page_key,
        tagline: production.tagline,
        description: production.description&.to_plain_text.presence,
        description_html: production.description&.body&.to_html.presence,
        poster_url: Api::Presenters.attachment_url(production.safe_poster_variant(:large)),
        updated_at: production.updated_at.iso8601,
        dates: listings.first(MAX_DATES).map { |listing| date_entry(listing) }
      }
    end
  end

  # One date in #about: when it is, and the title, tagline, description and
  # poster it goes by: its own where it has them, else the production's, so
  # a website shows one night's art and words without working out the
  # fallback itself (Tim, 2026-12-01). own names the ones that are the
  # date's own.
  def date_entry(listing)
    listing.association(:production).target = production
    show = listing.show
    show.association(:production).target = production
    starts = show.date_and_time.in_time_zone
    description = show.effective_description
    own = [ ("title" if listing.own_title), ("tagline" if show.tagline.present?), ("description" if show.description.present?),
            ("poster" if show.poster.attached?) ].compact
    {
      key: starts.strftime("%b-%-d").downcase, # ShortLink.date_suffix
      slug: listing.slug,
      starts_at: starts.iso8601,
      title: listing.display_title,
      tagline: show.effective_tagline,
      description: description&.to_plain_text.presence,
      description_html: description&.body&.to_html.presence,
      poster_url: Api::Presenters.attachment_url(show.safe_poster_variant(:large) || production.safe_poster_variant(:large)),
      own: own,
      updated_at: [ listing.updated_at, show.updated_at ].max.iso8601
    }
  end

  def announced?
    profile.organization.ticket_listings.where(production_id: production.id).where.not(status: "draft").exists?
  end

  private

  def date(listing)
    starts = listing.show.date_and_time.in_time_zone
    {
      key: starts.strftime("%b-%-d").downcase, # ShortLink.date_suffix
      slug: listing.slug,
      starts_at: starts.iso8601,
      long: starts.strftime("%A, %B %-d, %Y"),
      short: starts.strftime("%a, %b %-d"),
      time: starts.strftime("%-l:%M %p"),
      sold_out: listing.inventory.sold_out?
    }
  end
end
