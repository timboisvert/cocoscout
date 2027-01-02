# frozen_string_literal: true

# The public box office at cocoscout.com/tickets — no sign-in. A theater's page of
# upcoming shows, a production's dates, and each show's ticket page.
#
# Only theaters with ticketing switched on are public. A signed-in superadmin
# can preview one that isn't yet (with a banner saying so).
class TicketsController < ApplicationController
  include TicketingEmbeddable
  include VerifiedBuyer

  allow_unauthenticated_access

  # How many dates the box office page's full list shows before
  # "Show more dates".
  DATES_PER_PAGE = 30

  # These are pages: an address ending in .json or .xml (a crawler trying
  # "burly-oke.json?currency=USD", 2026-12-23) is not found, never an error.
  before_action :pages_only
  before_action :set_box_office, except: :ticket
  before_action :remember_campaign

  # An email to followers' links carry its campaign (FollowerMailer); kept a
  # week so a ticket bought from it counts on the email's page.
  CAMPAIGN_COOKIE = "cs_campaign"
  # A date the public sees listed: on sale or about to be, paused, or closed
  # online. Never a draft or a canceled one.
  PUBLIC_STATUSES = TicketListing::PUBLIC_STATUSES

  # The organization's page (Tim, 2026-10-18): a hero (name, welcome line,
  # the venue, a wide image), then either dates first (this weekend's shows
  # as cards, every date by day, one Show filter) or a poster wall (a tile
  # per production, soonest first), by Ticketing settings → Box office page.
  #
  # Dates under contract with other organizations are listed too, each
  # saying who sells it (ContractTicketPage; Tim, 2026-12-06): among the
  # organization's own dates when it has a box office, and as the whole page
  # when it has none.
  def box_office
    return contract_page if @contract_page

    all = page_listings
    @productions = all.map(&:production).uniq.sort_by(&:name)
    @production_filter = @productions.find { |p| p.public_key.present? && p.public_key == params[:production].to_s }
    @listings = all.select { |l| @production_filter.nil? || l.production_id == @production_filter.id }
    @passes = @production_filter ? [] : selling_passes
    # Its courses under contract with other organizations, under its dates.
    @course_cards = @production_filter ? [] : ContractTicketPage.course_cards(@ticketing_profile, url_for_course: ->(offering) { course_shortlink_path(code: offering.short_code) })
    @layout = @ticketing_profile.box_office_layout
    @page_colors = with_embed_colors(PageColors.for(@ticketing_profile))
    @storefront_no_header = true
    @venue = selling_listings.map { |l| l.show.location }.compact.tally.max_by { |_, n| n }&.first if @ticketing_profile.show_address?
    # The rail at the top: the next seven days (Tim, 2026-10-18: "this
    # weekend" from a Sunday caught one Wednesday show), up to eight. A thin
    # week widens to the next few shows, whatever their dates.
    today = Date.current
    week = @listings.select { |l| l.show.date_and_time.to_date.between?(today, today + 6) }
    if week.size >= 2
      @coming_up = week.first(8)
      @coming_up_heading = "This week"
    else
      @coming_up = @listings.first(6)
      @coming_up_heading = "Coming up"
    end
    # The full list comes a page at a time (Tim, 2026-12-20: a box office
    # with 185 dates was 22 screens on a phone): the next DATES_PER_PAGE
    # dates, finishing the day the last one falls on, and Show more dates
    # brings the next page in under them.
    all_pages = @listings.group_by { |l| l.show.date_and_time.to_date }.each_with_object([ {} ]) do |(day, on_day), pages|
      pages << {} if pages.last.values.sum(&:size) >= DATES_PER_PAGE
      pages.last[day] = on_day
    end
    @date_page_list = all_pages.first(params[:dates].to_i.clamp(1, 100))
    @dates_left = @listings.size - @date_page_list.sum { |page| page.values.sum(&:size) }
    @tonight = @listings.select { |l| l.show.date_and_time.to_date == today }
    @production_rows = @listings.group_by(&:production).map do |production, dates|
      { production: production, next: dates.first, count: dates.size, from: dates.filter_map { |l| helpers.listing_from_price_cents(l) }.min }
    end.sort_by { |row| row[:next].show.date_and_time }
  end

  # /tickets/<org>/<slug>: a date's ticket page, or — when the slug is a
  # production's public key — the production's page with all its dates.
  # A date's own link opens the production's page with that date chosen
  # (Tim, 2026-10-18: one page, however you got there).
  def event
    @listing = @organization.ticket_listings.find_by(slug: params[:event])
    unless @listing
      key = params[:event].to_s.downcase
      found = ProductionTicketing.production_at(@organization, key) || @organization.productions.find_by(public_key: key) ||
              production_once_at(key)
      # A page that changed its address (a show renamed, in ticketing's
      # Sales & page or on the production): the old one still lands, on the
      # one it has now, query and all.
      if found && found.ticket_page_key != key
        return redirect_to(request.fullpath.sub(%r{/#{Regexp.escape(params[:event].to_s)}(?=\?|\z)}, "/#{found.ticket_page_key}"), status: :moved_permanently)
      end
      return production(found)
    end

    # A draft's page is for the organization's managers (and superadmins)
    # checking it before it goes on sale. So is the page of a draft that
    # was canceled with its show: it was never announced, so "This show was
    # canceled" isn't for the public to read.
    unless @listing.announced?
      raise ActiveRecord::RecordNotFound unless preview_viewer?(@organization)

      @preview = true
    end
    production(@listing.production, chosen: @listing)
  end

  # What a phone camera opens from a ticket's QR code: the ticket itself.
  def ticket
    @ticket = Ticket.includes(ticket_order: { ticket_listing: [ :organization, { show: :location } ] }).find_by(code: params[:code])
    # The code a ticket had before it was transferred: the page says where it went.
    return transferred_ticket unless @ticket

    # A code from an earlier email opens the ticket that replaced it.
    now = @ticket.current
    return redirect_to(tickets_ticket_path(code: now.code), status: :see_other) unless now == @ticket

    @listing = @ticket.ticket_listing
    @ticketing_profile = TicketingProfile.for(@listing.organization)
  end

  private

  # A code that stopped working when its ticket was transferred (or taken
  # back): no code is drawn, only where the ticket went.
  def transferred_ticket
    @transfer = TicketTransfers.trace(params[:code]) or raise ActiveRecord::RecordNotFound
    @words = TicketTransfers.scan_words(@transfer)
    @listing = @transfer.ticket.ticket_listing
    @ticketing_profile = TicketingProfile.for(@listing.organization)
    render :transferred
  end

  def pages_only
    # A client that accepts anything ("*/*") gets the page, as before.
    head :not_found unless request.format.html? || request.format == Mime::ALL
  end

  # The production that used to be at this address: its ticket page's own
  # (ProductionTicketing#old_page_keys), or its public URL (Production#old_keys).
  def production_once_at(key)
    ProductionTicketing.production_once_at(@organization, key) || @organization.productions.where.not(old_keys: [ nil, "" ]).find do |candidate|
      Array(JSON.parse(candidate.old_keys)).include?(key)
    rescue JSON::ParserError
      false
    end
  end

  # The page with no box office (ContractTicketPage): the organization's
  # name, welcome line, wide image, and colors, a card per show under
  # contract, and the Follow box.
  def contract_page
    @cards = ContractTicketPage.cards(@ticketing_profile, url_for_listing: ->(listing) { helpers.box_office_listing_path(listing) },
                                                          url_for_course: ->(offering) { course_shortlink_path(code: offering.short_code) })
    @page_colors = with_embed_colors(PageColors.for(@ticketing_profile))
    @storefront_no_header = true
    courses, shows = @cards.partition(&:course)
    @storefront_sold_line = if courses.any? && shows.any? then "Tickets are sold, and registrations taken, by the organization named with each one."
    elsif courses.any? then "Registrations are taken by the organization named with each course."
    else "Tickets are sold by the organization named with each show."
    end
    @follow_state = follow_state
    render :contract_page
  end

  # The Follow box after an address went in (TicketPageFollowsController):
  # "sent", with the address when this browser kept it.
  def follow_state
    params[:follow] == "sent" ? { sent: true, email: flash[:follow_email].presence } : {}
  end

  # The organization's own dates and, with the switch on, its dates under
  # contract with other organizations, soonest first.
  def page_listings
    @page_listings ||= Ticketing::PageReads.load((selling_listings + ContractTicketPage.listings(@ticketing_profile)).uniq.sort_by { |listing| listing.show.date_and_time })
  end

  # A buyer who arrived from an organization's ticket page for a date this
  # one sells under contract: the way back to it ("More from ...").
  def more_from(production)
    return nil if embed?

    from = ContractTicketPage.organization_for(params[:utm_campaign].presence || cookies[CAMPAIGN_COOKIE])
    return nil unless from && from.id != @organization.id && ContractTicketPage.lists?(from, production)

    from
  end

  def remember_campaign
    campaign = params[:utm_campaign].to_s
    return unless campaign.match?(/\Afe-\d+\z/) || campaign.match?(ContractTicketPage::CAMPAIGN)

    cookies[CAMPAIGN_COOKIE] = { value: campaign, expires: 7.days.from_now, httponly: true, same_site: :lax }
  end

  # The production's page: its dates as chips, and the chosen date's tickets
  # (?date= a date's slug, a day like 2026-10-17, or oct-17 as a short link
  # names it; else the first date on sale).
  def production(production, chosen: nil)
    raise ActiveRecord::RecordNotFound unless production

    @production = production
    if @preview && authenticated? && FirstSetup.waiting_to_sell(@organization)&.user_id == Current.user.id
      @setup_preview = params[:from] == "ticketing" ? manage_ticketing_path : manage_producer_setup_ticket_page_path
    end
    @listings = selling_listings.select { |l| l.production_id == @production.id }
    # With no dates on sale, the page offers the organization's newsletter
    # when it has one (Tim, 2026-12-21), so a visitor hears of the next dates.
    @follow_state = follow_state if @listings.empty? && chosen.nil? && OpenSections.own_things?(@organization, :mailing_lists)
    # A draft being previewed isn't on sale, so it isn't among the dates; it
    # joins them for its own page.
    @listings = (@listings + [ chosen ]).sort_by { |l| l.show.date_and_time } if chosen && !@listings.include?(chosen)
    wanted = params[:date].to_s.downcase
    @listing = chosen ||
               @listings.find { |l| l.slug == wanted || l.show.date_and_time.to_date.iso8601 == wanted || ShortLink.date_suffix(l.show) == wanted } ||
               @listings.find { |l| l.selling? && !l.inventory.sold_out? } || @listings.first
    # Reached as one date (its own link, or ?date=): the page shares as that date.
    @dated = chosen.present? || params[:date].present?
    check_code(@listing)
    # The date it opens on lists only what's still selling online, so a
    # show whose online sales are over (the night's, after curtain) is found
    # by its own door.
    # The chosen date's colors, else its production's, else the box office's.
    @page_colors = with_embed_colors(PageColors.for(@ticketing_profile, @production.production_ticketing, @listing))
    @more_from = more_from(@production)
    @door_banner_listing = door_banner_for(@listing) || (door_banner_for(door_open_listing(production)) if authenticated? && !embed?)
    if @listing
      @tiers = @listing.ticket_tiers.active.select(&:listed?).reject { |t| t.hidden? && t.unlock_code != @code }
      @inventory = @listing.inventory
      @tax = TaxCalculator.for_ticket(@listing, @tiers.first, 10_000) if @tiers.any?
      @seat_payload = Ticketing::Seating.new(@listing).payload(tiers: @tiers.reject(&:bundle?).select(&:selling?)) if @listing.seated? && @tiers.any?
      @membership = current_membership(@organization)
      @members_presale = @listing.members_presale_open?
      @passes = selling_passes.select do |pass|
        pass.credit_kind? ? pass.coverages.any? { |coverage| coverage.production_id == @listing.production_id } : pass.rows.any? { |row| row.ticket_listing_id == @listing.id }
      end
    end
    # On the organization's own page (embed.js, plan:
    # ~/.claude/plans/cocoscout-api.md): the full picker, the date rail and
    # one date's tickets (data-view="full", once "card"); or just that date's
    # tickets (data-view="tickets").
    # A ticket button on that page opens the checkout sheet (sheet=1): the
    # same tickets, under one line naming the show and the date.
    if embed? && @listing
      return render(:card) if %w[card full].include?(params[:view])
      return render(:one_date) if params[:view] == "tickets" || sheet?
    end

    render :production
  end

  # A code typed on the page is checked right there: a discount for this
  # show, or a hidden ticket type's code. One that doesn't work isn't
  # applied, and the page says so (checkout checks again on its own).
  def check_code(listing)
    @code = params[:code].to_s.strip.upcase.presence
    return if @code.nil? || listing.nil?
    return if TicketCheckout.find_discount(listing, @code) || listing.ticket_tiers.active.any? { |t| t.hidden? && t.unlock_code == @code }

    @code_error = "That code doesn't work for this show."
    @code = nil
  end

  def set_box_office
    @ticketing_profile, moved = TicketingProfile.at_address(params[:org])
    raise ActiveRecord::RecordNotFound unless @ticketing_profile
    # An address the theater used before: send people to its current one.
    if moved
      return redirect_to(request.fullpath.sub("/#{params[:org]}", "/#{@ticketing_profile.slug}"), status: :moved_permanently)
    end

    # With no box office of its own, an organization that has dates under
    # contract with others still has its page (ContractTicketPage): that one
    # page, public, and nothing under it.
    @contract_page = !@ticketing_profile.enabled? && ContractTicketPage.page?(@ticketing_profile.organization)
    raise ActiveRecord::RecordNotFound if @contract_page && action_name != "box_office"

    @preview = !@ticketing_profile.enabled? && !@contract_page
    raise ActiveRecord::RecordNotFound if @preview && !preview_viewer?(@ticketing_profile.organization)

    @organization = @ticketing_profile.organization
    use_time_zone_of(@organization)
  end

  # Upcoming shows that are on sale or about to be (scheduled, paused,
  # sold out, closed online) — anything the public should see listed.
  def selling_listings
    # While the box office isn't open, the page is its managers' preview, and
    # shows the dates that go on sale when it opens (FirstSetup).
    statuses = @ticketing_profile.enabled? || @contract_page ? PUBLIC_STATUSES : PUBLIC_STATUSES + [ "draft" ]
    @selling_listings ||= @organization.ticket_listings
                                       .where(status: statuses)
                                       .joins(:show).where(shows: { canceled: false })
                                       .where("shows.date_and_time >= ?", Time.current)
                                       .includes(:ticket_tiers, production: :production_ticketing, show: %i[location location_space])
                                       .order("shows.date_and_time").to_a
  end

  # Passes buyers can get right now (TicketPass), soonest first.
  def selling_passes
    @selling_passes ||= @organization.ticket_passes.on_sale.includes(:coverages).to_a
                                     .select { |pass| pass.credit_kind? ? pass.selling_credits? : pass.selling? }
                                     .sort_by { |pass| pass.rows.first&.ticket_listing&.starts_at || Time.current }
  end

  # A show's page, opened while its door is open by someone who can work that
  # door, says to sell there (Tim, 2026-10-16: Andy tapped the sales link
  # after curtain, found sales closed, and took the card at the bar).
  # Buyers, signed out or not, never see it; nor does the embed.
  def door_banner_for(listing)
    return nil if listing.nil? || embed? || !authenticated?
    return nil unless DoorTonight.door_open?(listing)

    TicketingDoorAccess.level_for(Current.user, listing.organization) ? listing : nil
  end

  def door_open_listing(production)
    @organization.ticket_listings.where(production_id: production.id).joins(:show)
                 .where(shows: { date_and_time: 1.day.ago..1.day.from_now }).includes(:show).order("shows.date_and_time")
                 .find { |listing| DoorTonight.door_open?(listing) }
  end

  # Who may see a closed box office or a draft page: the organization's own
  # managers, anyone whose role gives them Ticketing, and superadmins.
  def preview_viewer?(organization)
    authenticated? && organization.present? && OrganizationAccess.allows?(Current.user, organization, :ticketing)
  end
end
