# frozen_string_literal: true

module Api
  # How the API describes each thing (plan: ~/.claude/plans/cocoscout-api.md).
  # Money is whole cents with a _cents name; times are ISO 8601 in the
  # organization's time zone (the request runs in it); ids are integers.
  # The MCP server and webhooks use these same shapes.
  module Presenters
    module_function

    def organization(org)
      profile = org.ticketing_profile
      {
        id: org.id,
        name: org.name,
        time_zone: org.time_zone,
        box_office_url: profile&.enabled? ? url(:tickets_box_office_url, org: profile.slug) : nil,
        pro: org.on_paid_plan?
      }
    end

    def location(location)
      {
        id: location.id,
        name: location.name,
        address1: location.address1,
        address2: location.address2,
        city: location.city,
        state: location.state,
        postal_code: location.postal_code,
        archived: location.archived_at.present?,
        rooms: location.location_spaces.map { |space| { id: space.id, name: space.name, capacity: space.capacity } }
      }
    end

    # profile: the organization's box office, for the ticket widget
    # (embed_html, the next date's card unless embed_view names another).
    def production(production, shows_range: nil, profile: :find, embed_view: nil)
      first, last = shows_range || [ nil, nil ]
      profile = production.organization&.ticketing_profile if profile == :find
      {
        id: production.id,
        name: production.name,
        tagline: production.tagline,
        description: production.description&.to_plain_text.presence,
        description_html: production.description&.body&.to_html.presence,
        poster_url: attachment_url(production.safe_poster_variant(:large)),
        archived: production.archived_at.present?,
        first_show_at: first&.iso8601,
        last_show_at: last&.iso8601,
        embed_html: production_embed_html(production, profile, view: embed_view),
        updated_at: production.updated_at.iso8601
      }
    end

    # A show (one date), with what's on sale for it when it's ticketed.
    # write: hidden and unlisted ticket types are shown too.
    #
    # Its tagline, description and poster are the ones it goes by: its own
    # where it has them, else its production's (Tim, 2026-12-01: "the API
    # always brings back for a given show whichever one is set at the deepest
    # level"). own names the ones that are the date's own.
    def show(show, write: false, embed_view: nil)
      listing = show.ticket_listing
      inventory = listing&.inventory
      types = listing ? ticket_types(listing, inventory, write: write) : []
      own = [ ("tagline" if show.tagline.present?), ("description" if show.description.present?), ("poster" if show.poster.attached?) ].compact
      {
        id: show.id,
        production: { id: show.production_id, name: show.production&.name },
        name: show.secondary_name.presence,
        tagline: show.effective_tagline,
        description: show.effective_description&.to_plain_text.presence,
        own: own,
        event_type: show.event_type,
        starts_at: show.date_and_time&.iso8601,
        ends_at: show.ends_at&.iso8601,
        venue: venue(show),
        online: show.is_online == true,
        status: show_status(show, listing, inventory),
        seats_left: inventory&.remaining,
        capacity: inventory&.capacity,
        ticket_types: types,
        fees: listing ? Api::TicketingSetup::FEE_WORDS[listing.effective_fee_mode] : nil,
        sales_open_at: listing&.on_sale_at&.iso8601,
        sales_close_at: listing&.off_sale_at&.iso8601,
        url: listing_url(listing),
        embed_html: listing && listing.status != "draft" ? embed_html(listing, view: embed_view) : nil,
        embed_key: show.date_and_time ? ShortLink.date_suffix(show) : nil,
        poster_url: attachment_url(show.safe_poster_variant(:large) || show.production&.safe_poster_variant(:large)),
        course_id: show.course_offering_id,
        updated_at: [ show.updated_at, listing&.updated_at ].compact.max&.iso8601
      }
    end

    def show_status(show, listing, inventory)
      return "canceled" if show.canceled
      return "past" if show.date_and_time && show.date_and_time < Time.current
      return "not_ticketed" if listing.nil?

      case listing.status
      when "draft" then "draft"
      when "paused" then "paused"
      when "closed" then "door_only"
      when "canceled" then "canceled"
      else
        if listing.on_sale_at && listing.on_sale_at > Time.current then "scheduled"
        elsif inventory&.sold_out? then "sold_out"
        elsif listing.selling? then "on_sale"
        else "door_only"
        end
      end
    end

    def ticket_types(listing, inventory = listing.inventory, write: false)
      tiers = listing.ticket_tiers.select { |t| t.live? }
      tiers = tiers.reject { |t| t.hidden || t.unlisted? || !t.sells_online? } unless write
      tiers.map do |tier|
        {
          id: tier.id,
          name: tier.name,
          description: tier.description.presence,
          pricing: tier.pay_what_you_can? ? "pay_what_you_can" : "fixed",
          # Pay what you can: price_cents is the minimum (0 with none).
          price_cents: tier.price_cents,
          # Pay what you can on a page that adds taxes and fees: what a
          # ticket costs in all depends on the amount, so none is given.
          all_in_cents: (TicketPricing.all_in_price_cents(listing, tier) unless tier.pay_what_you_can? && listing.prices_before_extras?),
          pay_what_you_can: (pay_what_you_can(PricingOptions.for(listing)) if tier.pay_what_you_can?),
          seats_left: inventory.remaining(tier: tier),
          admits: tier.respond_to?(:admits) ? (tier.admits || 1) : 1,
          sold_where: tier.sells_at,
          hidden: tier.hidden == true,
          on_sale: tier.selling?
        }
      end
    end

    # The amounts a Pay what you can buyer chooses from (PricingOptions).
    def pay_what_you_can(options)
      { minimum_cents: options.minimum_cents, amounts_cents: options.amounts, another_amount: options.another_amount? }
    end

    def venue(show)
      location = show.location
      return nil unless location

      {
        location_id: location.id,
        name: location.name,
        room: show.location_space&.name,
        address1: location.address1,
        address2: location.address2,
        city: location.city,
        state: location.state,
        postal_code: location.postal_code
      }
    end

    # The per-show numbers (Ticketing::ListingStats).
    def show_sales(show)
      listing = show.ticket_listing
      return { show_id: show.id, ticketed: false } unless listing

      stats = Ticketing::ListingStats.of(listing)
      {
        show_id: show.id,
        ticketed: true,
        capacity: listing.inventory.capacity,
        sold: stats.sold,
        paid: stats.paid_sold,
        comps: stats.comps,
        sold_elsewhere: stats.sold_anywhere - stats.sold,
        checked_in: stats.checked_in,
        gross_cents: stats.gross_cents,
        net_cents: stats.net_cents,
        tax_cents: stats.tax_cents,
        refunded_cents: stats.refunded_cents,
        by_channel: stats.by_channel,
        ticket_types: stats.by_tier.map do |row|
          { id: row.tier.id, name: row.tier.name, pricing: row.tier.pay_what_you_can? ? "pay_what_you_can" : "fixed",
            sold: row.sold, comps: row.comps, sold_elsewhere: row.outside, seats_left: row.remaining, gross_cents: row.gross_cents,
            # Pay what you can: what each paid ticket brought in on average.
            average_paid_cents: (row.average_paid_cents if row.tier.pay_what_you_can?) }.compact
        end
      }
    end

    # A production's ticketing: whether it sells on CocoScout, and what every
    # date that uses it gets (PUT /v1/productions/:id/ticketing).
    def production_ticketing(production)
      setup = production.production_ticketing
      profile = production.organization.ticketing_profile
      selling = setup&.enabled? == true
      tiers = setup ? setup.ticket_tiers.select { |t| t.live? } : []
      {
        production_id: production.id,
        selling: selling,
        fees: Api::TicketingSetup::FEE_WORDS[setup&.fee_mode.presence || profile&.default_fee_mode || "buyer"],
        fees_from: setup&.fee_mode.present? ? "production" : "box_office",
        opens_days_before: setup&.schedule_mode == "relative" ? setup.opens_days_before : nil,
        closes_minutes_before: setup&.online_close_minutes,
        max_per_order: setup&.max_per_order || profile&.default_max_per_order,
        ticket_types: tiers.map do |tier|
          { id: tier.id, name: tier.name, description: tier.description.presence, price_cents: tier.price_cents, quantity: tier.quantity,
            pricing: tier.pricing, minimum_cents: (tier.price_cents if tier.pay_what_you_can?),
            pay_what_you_can: (pay_what_you_can(PricingOptions.for_production(setup)) if tier.pay_what_you_can?),
            hidden: tier.hidden == true, sold_where: tier.sells_at }
        end,
        shows_on_sale: selling ? setup.listings.where(status: "on_sale").joins(:show).where("shows.date_and_time > ?", Time.current).count : 0,
        url: selling && profile&.enabled? && production.ticket_page_key.present? ? url(:tickets_event_url, org: profile.slug, event: production.ticket_page_key) : nil
      }
    end

    # The box office itself (GET and PUT /v1/box_office): what every
    # production and date uses unless it says otherwise. The tax rule is
    # read-only here; it's set in Money settings.
    def box_office(org)
      profile = TicketingProfile.for(org)
      {
        open: profile.enabled?,
        slug: profile.slug,
        url: profile.enabled? ? url(:tickets_box_office_url, org: profile.slug) : nil,
        fees: Api::TicketingSetup::FEE_WORDS[profile.default_fee_mode],
        price_display: profile.price_display,
        max_per_order: profile.default_max_per_order,
        support_email: profile.support_email,
        welcome_line: profile.welcome_line.presence,
        reminder_days_before: profile.reminder_days_before,
        refund_policy: profile.refund_policy,
        refund_window_hours: profile.refund_window_hours,
        refund_policy_note: profile.refund_policy_note.presence,
        tax: ticket_tax(org)
      }
    end

    # The organization's standard tax on tickets, as its Money settings have it.
    def ticket_tax(org)
      rule = org.tax_rules.find_by(money_kind: "tickets", scope_type: nil)
      return { collected: false, exempt: rule&.exempt == true, included_in_price: false, rates: [] } if rule.nil? || rule.exempt || rule.tax_rates.none?

      { collected: true, exempt: false, included_in_price: rule.included?,
        rates: rule.tax_rates.order(:id).map { |rate| { name: rate.name, percent: rate.rate_bps / 100.0 } } }
    end

    # A checkout: an order still holding its seats, with where the buyer
    # pays. A test key's order is never saved, so its link is the sample
    # checkout page, which works without it (Api::SampleCheckout).
    def checkout(order, sample_url: nil)
      holding = order.status == "pending" && order.expires_at&.future?
      pwyc = PayWhatYouCanCheckout.new(order)
      order(order).merge(
        # Pay what you can with no amount yet: the buyer chooses on the
        # page, and total_cents is counted at the minimum until then.
        amount_to_choose: (holding && pwyc.offered? && !pwyc.chosen?),
        status: holding ? "holding" : (order.status == "pending" ? "expired" : order.status),
        expires_at: holding ? order.expires_at.iso8601 : nil,
        checkout_token: order.token,
        checkout_url: holding ? (sample_url || url(:tickets_checkout_url, token: order.token)) : nil
      )
    end

    # A patron (the 1.7 plan's §3): who they are and their figures. The
    # history is added by the endpoint that shows one patron.
    def patron(patron)
      {
        id: patron.id,
        name: patron.name,
        emails: patron.email_list,
        phone: patron.phone.presence,
        since: patron.first_seen_at&.iso8601,
        last_visit_at: patron.last_visit_at&.iso8601,
        tickets: patron.tickets_count,
        dates_attended: patron.dates_attended,
        spent_cents: patron.spent_cents,
        given_cents: patron.given_cents,
        member: patron.member,
        subscriber: patron.subscriber,
        household_id: patron.patron_household_id
      }
    end

    def order(order, tickets: true)
      {
        id: order.id,
        code: order.code,
        status: order.status,
        show_id: order.ticket_listing&.show_id,
        channel: order.channel,
        paid_where: { "cocoscout" => "cocoscout", "external" => "elsewhere", "cash" => "cash", "none" => "free" }[order.money_path] || order.money_path,
        buyer: { name: order.buyer_name, email: order.buyer_email, phone: order.buyer_phone.presence, follows: order.marketing_opt_in == true },
        subtotal_cents: order.subtotal_cents,
        discount_cents: order.discount_cents,
        tax_cents: order.tax_cents,
        fees_cents: order.buyer_fee_cents.to_i,
        total_cents: order.total_cents,
        refunded_cents: order.refunded_cents.to_i,
        discount_code: order.ticket_discount_code&.code,
        note: order.note.presence,
        sold_through_api: order.api_key_id.present?,
        paid_at: order.paid_at&.iso8601,
        created_at: order.created_at.iso8601,
        url: order.token.present? ? url(:tickets_order_url, token: order.token) : nil,
        tickets: tickets ? order.tickets.map { |t| ticket(t, include_order: false) } : nil
      }.compact
    end

    def ticket(ticket, include_order: true)
      {
        code: ticket.code,
        status: ticket.status,
        ticket_type: { id: ticket.ticket_tier_id, name: ticket.ticket_tier&.name },
        pricing: (ticket.ticket_tier&.pay_what_you_can? ? "pay_what_you_can" : "fixed"),
        show_id: ticket.ticket_listing&.show_id,
        holder_name: ticket.holder_name.presence || ticket.ticket_order&.buyer_name,
        # Set once the ticket was transferred to someone else, or sent as a gift.
        holder_email: ticket.holder_email.presence,
        transferred: ticket.transferred?,
        price_cents: ticket.price_cents,
        checked_in_at: ticket.checked_in_at&.iso8601,
        order_code: include_order ? ticket.ticket_order&.code : nil,
        url: url(:tickets_ticket_url, code: ticket.code)
      }.compact
    end

    def pass(pass)
      {
        id: pass.id,
        name: pass.name,
        kind: pass.kind,
        status: pass.status,
        description: pass.description.presence,
        price_cents: pass.price_cents,
        all_in_cents: (pass.all_in_price_cents rescue nil),
        credits: pass.credits,
        sold: pass.sold_count,
        left: pass.remaining,
        ends_on: pass.ends_on&.iso8601,
        url: (pass.organization.ticketing_profile ? url(:tickets_pass_url, org: pass.organization.ticketing_profile.slug, pass: pass.slug) : nil)
      }
    end

    def product(product)
      { id: product.id, name: product.name, description: product.description.presence, price_cents: product.price_cents,
        sold: product.sold_count, archived: product.archived_at.present? }
    end

    def discount_code(code)
      {
        id: code.id,
        code: code.code,
        kind: code.kind,
        amount_cents: code.kind == "fixed" ? code.amount_cents : nil,
        percent: code.kind == "percent" ? code.percent : nil,
        applies_to: code.ticket_listing_id ? { show_id: code.ticket_listing&.show_id } : (code.production_id ? { production_id: code.production_id } : "everything"),
        ticket_type_ids: code.ticket_tier_ids.presence,
        max_uses: code.max_uses,
        min_tickets: code.min_tickets,
        starts_at: code.starts_at&.iso8601,
        ends_at: code.ends_at&.iso8601,
        active: code.active,
        uses: code.uses_count
      }
    end

    # A run of a course. price_cents is its regular price; `prices` are its
    # prices by period (the course's, or the run's own), with the days each
    # holds for this run; current_price is the one in force today.
    # early_bird_price_cents and early_bird_until stay for tools written
    # before prices by period: they describe the period in force, if any.
    def course(offering)
      current = offering.current_price
      zone = CoursePrices.zone(offering.production.organization)
      # Pay what you can: what a student who chooses the minimum pays.
      quote = offering.pay_what_you_can? ? CoursePricing.pwyc_quote(offering, current.price_cents) : CoursePricing.quote(offering, current.price_cents)
      {
        id: offering.id,
        title: offering.title,
        subtitle: offering.subtitle.presence,
        production: { id: offering.production_id, name: offering.production&.name },
        status: offering.status,
        description: offering.description&.to_plain_text.presence,
        instructor: offering.instructor_name.presence,
        pricing: offering.pricing,
        price_cents: offering.price_cents,
        pay_what_you_can: (pay_what_you_can(PricingOptions.for_course(offering)) if offering.pay_what_you_can?),
        current_price_cents: current.price_cents,
        current_price: { name: current.name, price_cents: current.price_cents, through: current.last_day&.iso8601 },
        prices: offering.pay_what_you_can? ? [] : CoursePrices.schedule(offering).map { |row| { name: row.period.name, price_cents: row.period.price_cents, from: row.first_day&.iso8601, through: row.last_day&.iso8601 } },
        fees: Api::TicketingSetup::FEE_WORDS[offering.effective_fee_mode],
        student_pays_cents: quote.total_cents,
        tax_cents: quote.tax_cents,
        fees_cents: quote.buyer_fee_cents,
        early_bird_price_cents: (current.price_cents if current.period?),
        early_bird_until: (zone.local(current.last_day.year, current.last_day.month, current.last_day.day).end_of_day.iso8601 if current.period?),
        capacity: offering.capacity,
        spots_left: offering.spots_remaining,
        registration_opens_at: offering.opens_at&.iso8601,
        registration_closes_at: offering.closes_at&.iso8601,
        accepting_registrations: offering.accepting_registrations?,
        head_start_until: (offering.head_start_until.iso8601 if offering.head_start?),
        waitlist: { open: CourseWaitlist.open?(offering), waiting: offering.waitlist_entries.where(status: "waiting").count },
        course_url: url(:course_page_url, key: offering.production.public_key),
        sessions: offering.sessions.map { |s| { show_id: s.id, starts_at: s.date_and_time&.iso8601, canceled: s.canceled == true } },
        url: offering.short_code.present? ? url(:course_shortlink_url, code: offering.short_code) : nil
      }
    end

    def registration(registration)
      person = registration.person
      {
        id: registration.id,
        course_id: registration.course_offering_id,
        status: registration.status,
        student: { name: person&.name, email: person&.email.presence || registration.user&.email_address },
        pricing: registration.pay_what_you_can? ? "pay_what_you_can" : "fixed",
        price_name: registration.pay_what_you_can? ? TicketTier::PWYC_NAME : registration.price_name,
        amount_cents: registration.amount_cents,
        tax_cents: registration.tax_cents,
        fees_cents: registration.buyer_fee_cents.to_i,
        total_cents: registration.total_cents,
        channel: registration.channel,
        registered_at: (registration.registered_at || registration.created_at)&.iso8601,
        paid_at: registration.paid_at&.iso8601,
        refunded_at: registration.refunded_at&.iso8601
      }
    end

    def mailing_list(list, count: nil)
      { id: list.id, name: list.name, main: list.kind == "main", archived: list.archived_at.present?,
        followers: count || list.followers.subscribed.count }
    end

    def follower(follower)
      {
        id: follower.id,
        name: follower.name.presence,
        email: follower.email,
        status: follower.status,
        lists: follower.mailing_lists.reject(&:for_contractor?).map { |l| { id: l.id, name: l.name } },
        followed_at: (follower.consented_at || follower.created_at)&.iso8601,
        unsubscribed_at: follower.unsubscribed_at&.iso8601,
        sources: follower.follower_sources.sort_by(&:occurred_at).last(5).map { |s| { kind: s.kind, production_id: s.production_id, at: s.occurred_at&.iso8601 } }
      }
    end

    def webhook_endpoint(endpoint, secret: false)
      { id: endpoint.id, url: endpoint.url, description: endpoint.description, events: endpoint.events.presence || "all",
        mode: endpoint.mode, enabled: !endpoint.disabled?, secret: secret ? endpoint.secret : nil,
        created_at: endpoint.created_at.iso8601 }.compact
    end

    # embed.js's views (TicketEmbedsController), smallest first; ?embed_view=
    # picks one, and leaving it out is single (once called next, which
    # still works).
    EMBED_VIEWS = %w[link button single dates tickets full box-office].freeze

    # The ticket widget for a date, for any web page: the single show card on that
    # date (Tim, 2026-11-30), or another view.
    def embed_html(listing, view: nil)
      profile = listing.organization.ticketing_profile
      return nil unless profile

      embed_snippet(profile, listing.slug, view, href: listing_url(listing))
    end

    # A production's ticket widget: the single show card on its next date on sale. Nil when it isn't
    # set up to sell tickets.
    def production_embed_html(production, profile, view: nil)
      return nil unless profile
      return nil unless production.production_ticketing || production.ticket_listings.where.not(status: "draft").exists?

      key = production.ticket_page_key
      embed_snippet(profile, key, view, href: url(:tickets_event_url, org: profile.slug, event: key))
    end

    def embed_snippet(profile, event, view, href:)
      org = %(data-cocoscout-tickets="#{ERB::Util.h(profile.slug)}")
      show = %(data-event="#{ERB::Util.h(event)}")
      tag = case view
      when "link" then %(<a href="#{ERB::Util.h(href)}" #{org} data-view="link">Tickets</a>)
      when "box-office" then %(<div #{org} data-view="box-office"></div>)
      when nil, "single", "next" then %(<div #{org} #{show}></div>)
      else %(<div #{org} #{show} data-view="#{ERB::Util.h(view)}"></div>)
      end
      %(#{tag}\n<script src="#{url(:tickets_embed_script_url)}" async></script>)
    end

    def listing_url(listing)
      return nil unless listing && listing.status != "draft"

      profile = listing.organization.ticketing_profile
      profile ? url(:tickets_event_url, org: profile.slug, event: listing.slug) : nil
    end

    def attachment_url(variant)
      return nil unless variant

      Rails.application.routes.url_helpers.rails_representation_url(variant, **url_options)
    rescue StandardError
      nil
    end

    def url(helper, **args)
      Rails.application.routes.url_helpers.public_send(helper, **args, **url_options)
    end

    def url_options
      Rails.application.config.action_mailer.default_url_options || { host: "cocoscout.com", protocol: "https" }
    end
  end
end
