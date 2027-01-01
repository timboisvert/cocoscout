# frozen_string_literal: true

module TicketingHelper
  # A tax period in words: "September 2026", "Q3 2026", or the dates.
  def sales_tax_period_label(from, to)
    if from == from.beginning_of_month && to == from.end_of_month
      from.strftime("%B %Y")
    elsif from == from.beginning_of_quarter && to == from.end_of_quarter
      "Q#{((from.month - 1) / 3) + 1} #{from.year}"
    else
      "#{from.strftime('%b %-d, %Y')} to #{to.strftime('%b %-d, %Y')}"
    end
  end

  # Where a show's sales stand, in words and a badge color. Sold out wins over
  # "on sale"; a scheduled opening says when.
  def ticket_listing_status_badge(listing, inventory = listing.inventory, at: Time.current)
    case listing.status
    when "draft" then [ "Draft", "bg-gray-100 text-gray-600" ]
    when "paused" then [ "Paused", "bg-amber-100 text-amber-700" ]
    when "closed" then [ "Online sales closed", "bg-gray-100 text-gray-600" ]
    when "canceled" then [ "Canceled", "bg-red-100 text-red-700" ]
    else
      if inventory.sold_out? then [ "Sold out", "bg-pink-100 text-pink-700" ]
      elsif listing.on_sale_at&.>(at) then [ "Opens #{listing.on_sale_at.strftime('%b %-d')}", "bg-blue-100 text-blue-700" ]
      elsif listing.off_sale_at && listing.off_sale_at <= at then [ "Online sales closed", "bg-gray-100 text-gray-600" ]
      else [ "On sale", "bg-green-100 text-green-700" ]
      end
    end
  end

  # The image a show's ticket page leads with (Show#ticket_page_image), as a
  # display-sized image that keeps its own shape (never cropped). Returns
  # [image, page_image], or nil when the show and production have no image.
  def ticket_page_image(listing)
    page_image = listing.show.ticket_page_image
    return nil unless page_image

    image = begin
      page_image.attachment.variant(page_image.wide? ? :display : :large)
    rescue ActiveStorage::InvariableError, ActiveStorage::FileNotFoundError
      page_image.attachment
    end
    [ image, page_image ]
  end

  # A picture's full address (https://cocoscout.com/rails/active_storage/...),
  # for og:image and an Event's image: link previews (Messages, Facebook,
  # Slack) and search engines can't use the relative one url_for gives.
  def full_image_address(image)
    image && polymorphic_url(image)
  end

  # A date on an organization's own ticket page: its own open its own page;
  # one another organization sells under contract opens that organization's
  # page for the date, carrying where the buyer came from (ContractTicketPage).
  def box_office_listing_path(listing)
    return tickets_event_path(org: @ticketing_profile.slug, event: listing.slug, **embed_params) if listing.organization_id == @ticketing_profile.organization_id

    tickets_event_path(org: seller_page_slug(listing.organization), event: listing.slug,
                       utm_campaign: ContractTicketPage.campaign_key(@ticketing_profile.organization), **embed_params)
  end

  # A production's tile on the poster wall, the same way.
  def box_office_production_path(production)
    return tickets_event_path(org: @ticketing_profile.slug, event: production.ticket_page_key, **embed_params) if production.organization_id == @ticketing_profile.organization_id

    tickets_event_path(org: seller_page_slug(production.organization), event: production.ticket_page_key,
                       utm_campaign: ContractTicketPage.campaign_key(@ticketing_profile.organization), **embed_params)
  end

  # "Tickets from Stars & Garters" for a date another organization sells
  # under contract; nil for the organization's own.
  def sold_by_line(listing)
    return nil if listing.organization_id == @ticketing_profile.organization_id

    "Tickets from #{listing.organization.name}"
  end

  def seller_page_slug(organization)
    @seller_page_slugs ||= {}
    @seller_page_slugs[organization.id] ||= TicketingProfile.for(organization).slug
  end

  # Which image that is, in words a manager reads.
  def ticket_page_image_source(page_image)
    return "No image yet" unless page_image

    whose = if page_image.own? then "This show's"
    elsif page_image.partner? then possessive(page_image.from)
    else "The production's"
    end
    "#{whose} #{page_image.wide? ? 'wide image' : 'poster'}"
  end

  # "Rising Stars'" / "Improv Night's".
  def possessive(name)
    name.to_s.end_with?("s") ? "#{name}'" : "#{name}'s"
  end

  # A production's public ticket page, by its key: /tickets/<org>/<production-key>.
  def ticket_production_path(profile, production, **options)
    tickets_event_path(org: profile.slug, event: production.ticket_page_key, **options)
  end

  def ticket_production_url(profile, production, **options)
    tickets_event_url(org: profile.slug, event: production.ticket_page_key, **options)
  end

  # A date as its pages name it: "Sat, Oct 5 · 7:30 PM".
  def ticket_listing_date_label(listing)
    listing.show.date_and_time.strftime("%a, %b %-d · %-l:%M %p")
  end

  # The trail above every page about one date: Ticketing / Productions / its
  # production / the date (left off on the date's own page).
  def ticket_listing_breadcrumbs(listing, include_date: true)
    crumbs = [ [ "Ticketing", manage_ticketing_path ], [ "Productions", manage_ticket_listings_path ],
               [ listing.production.name, manage_production_ticketing_path(listing.production) ] ]
    crumbs << [ ticket_listing_date_label(listing), manage_ticket_listing_path(listing) ] if include_date
    crumbs
  end

  # The choices for when a ticket page says "Only N left": the usual few,
  # the current value if it's something else, and not at all.
  def low_stock_choices(current = nil)
    counts = ([ 3, 5, 10, 15, 20 ] + [ current.to_i ]).select(&:positive?).uniq.sort
    counts.map { |n| [ "When #{n} or fewer are left#{' (the usual)' if n == TicketListing::LOW_STOCK_DEFAULT}", n ] } + [ [ "Never", 0 ] ]
  end

  # Who each side is on a production's or a date's Comps settings (Tim,
  # 2026-11-21: by then we know): the production by name, and the contractor
  # by name when there's one.
  def comp_side_names(production, listing: nil)
    contracts = listing ? TicketSalesAccess.contracts_for(listing) : TicketSalesAccess.contracts_for_production(production)
    names = contracts.map { |contract| contract.contractor_name.to_s.strip }.reject(&:blank?).uniq
    { team: production.name, contract: names.one? ? names.first : "the contractor" }
  end

  # "Issue comps · 2 of 4 left", or "Give comps" with no limit.
  def comp_allowance_button(allowance)
    allowance[:left] ? "Issue comps · #{allowance[:left]} of #{allowance[:team_limit] || allowance[:date_left]} left" : "Issue comps"
  end

  # Whether a production's or a date's Comps settings ask about a contract
  # (Tim, 2026-11-21): only when it is on one, under the production's own
  # questions. The box office always asks.
  def comp_contracted?(production, listing: nil)
    if listing then TicketSalesAccess.contracts_for(listing).any?
    else production.third_party? || production.contracts.where.not(status: %w[draft cancelled]).exists?
    end
  end

  # Where a date's comp rules come from (CompRules), for "comps are off on …".
  def comp_rules_where(listing)
    case listing.comp_rules_source
    when :listing then "this date's Comps tab"
    when :production then "#{possessive(listing.production.name)} Comps tab"
    else "Ticketing settings → Comps"
    end
  end

  # "$20.00" / "Free"
  def ticket_price(cents)
    cents.to_i.zero? ? "Free" : number_to_currency(cents / 100.0)
  end

  PriceBreakdown = Data.define(:rows, :total_cents)

  # The checkout summary's lines for a ticket order: tickets by type,
  # products, then the discount, fees and added tax (muted). Rendered by
  # shared/checkout/_summary.
  # What a checkout is paying for. One show without a pass reads as it always
  # has (ticket_summary_lines); a pass is one line ("2 × Twilight Double
  # Feature"), with any other shows' tickets, products, discounts, fees and
  # tax across the whole purchase.
  def checkout_summary_lines(order)
    orders = order.ticket_purchase ? order.ticket_purchase.ticket_orders.to_a : [ order ]
    tickets = orders.flat_map { |o| o.tickets.to_a }
    return ticket_summary_lines(order) if orders.size == 1 && tickets.none?(&:ticket_pass_id)

    items = orders.flat_map { |o| o.ticket_order_items.to_a }
    passes, singles = tickets.partition(&:ticket_pass)
    lines = passes.group_by(&:ticket_pass).map do |pass, rows|
      people = rows.size / [ rows.map(&:ticket_listing_id).uniq.size, 1 ].max
      [ "#{people} × #{pass.name}", rows.sum { |t| t.price_cents - t.discount_cents }, false ]
    end
    singles.group_by { |t| [ t.ticket_listing, t.bundle_tier || t.ticket_tier ] }.each do |(listing, tier), rows|
      count = rows.size / [ tier.admits.to_i, 1 ].max
      lines << [ "#{ticket_line_words(tier, count, rows)} · #{listing.display_title}#{seat_words(rows)}", rows.sum(&:price_cents), false ]
    end
    items.each { |item| lines << [ "#{item.quantity} × #{item.name}", item.price_cents, false ] }
    discount = singles.sum { |t| t.discount_cents - t.certificate_discount_cents }
    lines << [ "Discount", -discount, true ] if discount.positive?
    lines << certificate_discount_line(orders) if certificate_discount_line(orders)
    fees = orders.sum(&:buyer_fee_cents)
    lines << [ "Fees", fees, true ] if fees.positive?
    TaxLine.where(taxable: tickets + items, included: false).group(:name, :rate_bps).sum(:tax_cents).each do |(name, rate_bps), cents|
      lines << [ "#{name} #{format('%g', rate_bps / 100.0)}%", cents, true ] if cents.positive?
    end
    lines
  end

  # " · Orchestra C 14, C 15" after a line of tickets with seats.
  # Where a season, a multi-show pass, and memberships sit under Ticketing:
  # the one page that holds them with group sales (Tim, 2026-12-09).
  def ticket_group_breadcrumbs(booking = nil)
    crumbs = ticket_programs_breadcrumbs + [ [ "Group sales", manage_ticket_group_sales_path ] ]
    crumbs << [ booking.name, manage_ticket_listing_group_path(booking.ticket_listing, booking) ] if booking
    crumbs
  end

  # "Friday, January 22", with the year when it is not this one.
  def group_day(date)
    date.strftime(date.year == Date.current.year ? "%A, %B %-d" : "%A, %B %-d, %Y")
  end

  def ticket_programs_breadcrumbs(pass = nil)
    crumbs = [ [ "Ticketing", manage_ticketing_path ], [ Ticketing::ProgramsPage::NAME, manage_ticket_programs_path ] ]
    crumbs << [ pass.name, manage_ticket_pass_path(pass) ] if pass
    crumbs
  end

  # A party's table is named once, however many of them sit at it. Seats go
  # in order along the row, "B 3, B 4", as the door says them.
  def seat_words(tickets)
    labels = tickets.sort_by { |t| [ t.seat&.row_label.to_s, t.seat&.number.to_i, t.id.to_i ] }.filter_map(&:seat_label).uniq
    labels.any? ? " · #{labels.join(', ')}" : ""
  end

  # "Table 9" (or "Tables 9 and 10") when these tickets sit at tables that
  # go to one party on this date; nil otherwise. One query for the date.
  def party_table_words(listing, tickets)
    @party_table_labels ||= {}
    at_tables = Seat.joins(:seat_section).where(seat_sections: { kind: "tables", table_sale: %w[party table] })
    labels = @party_table_labels[listing.id] ||= listing.seated? ? at_tables.where(seat_sections: { seat_chart_id: listing.effective_seat_chart.id }).pluck(:id, :row_label).to_h : {}
    tables = tickets.filter_map { |ticket| labels[ticket.seat_id] }.uniq
    return nil if tables.empty?

    "#{'Table'.pluralize(tables.size)} #{tables.map { |label| label.sub(/\AT(?=\d)/, '') }.to_sentence}"
  end

  # "2 × General", or for Pay what you can "2 × Pay what you can, $20.00
  # each" (one amount for every ticket), before it's chosen "2 × Pay what
  # you can, amount not chosen yet".
  def ticket_line_words(tier, count, rows, order: nil)
    return "#{count} × #{tier.name}" unless tier.pay_what_you_can?
    return "#{count} × #{tier.name}, amount not chosen yet" if order && order.pending? && order.pwyc_amount_cents.nil?

    # A cash total split unevenly (the odd cents on the first ticket) is
    # said in all, never as "each".
    prices = rows.map(&:price_cents)
    return "#{count} × #{tier.name}, #{number_to_currency(prices.sum / 100.0)} in all" if prices.uniq.size > 1

    "#{count} × #{tier.name}, #{number_to_currency(prices.first / 100.0)}#{' each' if count > 1}"
  end

  # What a gift certificate the organization issued took off the tickets
  # (1.7: a discount, so it's a line above the total, never a payment).
  CERTIFICATE_LINE = "Gift certificate"

  def certificate_discount_line(orders)
    cents = orders.sum(&:certificate_discount_cents)
    return nil unless cents.positive?

    code = orders.filter_map(&:ticket_gift_certificate).first&.code
    [ "#{CERTIFICATE_LINE}#{" (#{code})" if code}", -cents, true ]
  end

  def ticket_summary_lines(order)
    tickets = order.tickets.to_a
    items = order.ticket_order_items.to_a
    lines = tickets.group_by { |t| t.bundle_tier || t.ticket_tier }.map do |tier, rows|
      count = rows.size / [ tier.admits.to_i, 1 ].max
      [ "#{ticket_line_words(tier, count, rows, order: order)}#{seat_words(rows)}", rows.sum(&:price_cents), false ]
    end
    items.each { |item| lines << [ "#{item.quantity} × #{item.name}", item.price_cents, false ] }
    own_discount = order.discount_cents - order.certificate_discount_cents
    if own_discount.positive?
      lines << [ "Discount#{" (#{order.ticket_discount_code.code})" if order.ticket_discount_code}", -own_discount, true ]
    end
    lines << certificate_discount_line([ order ]) if certificate_discount_line([ order ])
    lines << [ "Fees", order.buyer_fee_cents, true ] if order.buyer_fee_cents.positive?
    TaxLine.where(taxable: tickets + items, included: false).group(:name, :rate_bps).sum(:tax_cents).each do |(name, rate_bps), cents|
      lines << [ "#{name} #{format('%g', rate_bps / 100.0)}%", cents, true ] if cents.positive?
    end
    lines
  end

  # What one ticket of a tier is made of, for the panel under its price on
  # the show's page: the ticket, the fees, the tax, adding up to the all-in
  # price shown (TicketPricing's own math). One row means there's nothing to
  # break down.
  def ticket_price_breakdown(listing, tier)
    # A type admitting several people is taxed and priced ticket by ticket.
    price = tier.current_price_cents(listing)
    taxes = tier.seat_prices(price).map { |cents| TaxCalculator.for_ticket(listing, tier.base_tier, cents) }
    taxed = taxes.flat_map(&:lines).reject(&:exempt)
    label = ticket_tax_label(taxed, rate: false)
    included = taxed.select(&:included).sum(&:tax_cents)
    added = taxes.sum(&:added_cents)
    total = TicketPricing.all_in_price_cents(listing, tier)
    fees = total - price - added

    # Tax inside the price is shown apart too, so the rows always add up.
    rows = [ [ tier.bundle? ? tier.name : "Ticket", price - included ] ]
    rows << [ "Fees", fees ] if fees.positive?
    rows << [ label, included + added ] if (included + added).positive?
    PriceBreakdown.new(rows: rows, total_cents: total)
  end

  # "Sales tax 10.25%" ("Sales tax" where space is tight), or just "Tax"
  # when several apply.
  def ticket_tax_label(lines, rate: true)
    return "Tax" unless lines.map { |line| [ line.name, line.rate_bps ] }.uniq.one?

    rate ? "#{lines.first.name} #{format('%g', lines.first.rate_bps / 100.0)}%" : lines.first.name
  end

  # The short address a date is shared at: cocoscout.com/t/K7M2P/oct-10.
  def ticket_public_path_text(listing)
    "cocoscout.com#{ShortLink.canonical_for!(listing.production).short_path(ShortLink.date_suffix(listing.show))}"
  end

  # How a show's sales read to a buyer: nil when it's simply on sale.
  # Where a show is, for a public list: the location, with its room when the
  # location has more than one (every show has a room now, and "Main room"
  # alone says nothing).
  def public_place_name(show)
    location = show.location
    return nil unless location

    [ location.name, show.room_name ].compact.join(" · ")
  end

  def public_listing_note(listing, inventory = listing.inventory, at: Time.current)
    return "Sold out" if inventory.sold_out?
    return "Not on sale right now" if listing.status == "paused"
    return "Tickets at the door" if listing.status == "closed" || (listing.off_sale_at && listing.off_sale_at <= at)
    return "On sale #{listing.on_sale_at.strftime('%b %-d')}" if listing.on_sale_at&.>(at)

    listing.low_stock_note(inventory.remaining)
  end

  # The lowest price a buyer can see for a show, for "From $21.42": all-in,
  # or the ticket's own price when the box office shows prices that way.
  # A Pay what you can date's is its minimum (0 with none): the amount a
  # buyer chooses already holds the fees and tax.
  def listing_from_price_cents(listing)
    listing_public_tiers(listing).map { |tier| TicketPricing.shown_price_cents(listing, tier) }.min
  end

  # A date priced Pay what you can, in words: "Pay what you can", never
  # "Free", and never "from" its minimum (Tim, 2026-12-22: naming the
  # minimum encourages people to pay it). Nil for a fixed-price date.
  def listing_pwyc_words(listing)
    tier = listing_public_tiers(listing).find(&:pay_what_you_can?)
    return unless tier

    TicketTier::PWYC_NAME
  end

  def listing_public_tiers(listing)
    listing.ticket_tiers.select { |tier| tier.live? && !tier.hidden? && tier.sells_online? }
  end

  # "Free", "From $21.42", or "From $20.00 + taxes & fees" when the box
  # office shows prices before taxes and fees and this date adds any.
  def listing_from_price_text(listing, from, word: "From")
    if (pwyc = listing_pwyc_words(listing))
      return pwyc
    end
    return (word == "From" ? "Free" : "free") if from.zero?

    extras = if listing.prices_before_extras?
      tax_added = listing_public_tiers(listing).any? { |tier| TicketPricing.added_tax_cents(listing, tier).positive? }
      ticket_price_extras(listing, tax_added: tax_added)
    end
    "#{word} #{number_to_currency(from / 100.0)}#{" + #{extras}" if extras}"
  end

  # What a buyer pays on top of a ticket's own price, in words: "taxes &
  # fees", "tax", "fees", or nil. Fees only when the buyer pays them, tax
  # only when it's added on top.
  def ticket_price_extras(listing, tax_added:)
    fees = listing.buyer_pays_fees?
    if fees && tax_added then "taxes & fees"
    elsif fees then "fees"
    elsif tax_added then "tax"
    end
  end

  # What stands beside a ticket's shown price: all in, what it includes
  # ("incl. taxes & fees", "incl. fees", "incl. tax"); before taxes and fees,
  # what's added ("+ taxes & fees", "+ fees", "+ tax"). Tax that's inside the
  # price is "incl. tax" either way.
  def ticket_price_note(listing, taxed:, tax_added:)
    extras = ticket_price_extras(listing, tax_added: tax_added)
    if listing.prices_before_extras?
      return "+ #{extras}" if extras

      taxed ? "incl. tax" : nil
    elsif extras
      "incl. #{extras}"
    elsif taxed
      "incl. tax"
    end
  end

  # The QR a ticket carries: its own /tickets/v page, which the door scanner reads
  # and a phone camera opens.
  def ticket_qr_svg(ticket)
    RQRCode::QRCode.new(tickets_ticket_url(code: ticket.code))
                   .as_svg(module_size: 4, standalone: true, use_path: true, viewbox: true, svg_attributes: { class: "w-full h-auto" })
                   .html_safe
  end

  # A QR code for any link, as inline SVG: the door's "scan to pay" code.
  def link_qr_svg(url)
    RQRCode::QRCode.new(url).as_svg(module_size: 6, standalone: true, use_path: true, viewbox: true,
                                    svg_attributes: { class: "w-full h-auto" }).html_safe
  end

  # Stripe's browser-side key, read like the secret key in the Stripe
  # initializer: the environment first, then credentials.
  def stripe_publishable_key
    ENV["STRIPE_PUBLISHABLE_KEY"].presence || Rails.application.credentials.dig(:stripe, :publishable_key)
  end
end
