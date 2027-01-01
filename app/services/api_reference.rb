# frozen_string_literal: true

# The one description of the CocoScout API (plan: ~/.claude/plans/cocoscout-api.md).
# The reference pages at /developers/reference, /developers/openapi.json,
# and /developers/llms.txt are all drawn from it, and
# spec/requests/developers_spec.rb checks every endpoint here is routed, so
# the docs can't drift from the code.
module ApiReference
  module_function

  BASE = "https://api.cocoscout.com/v1"

  Field = Data.define(:name, :type, :description, :required) do
    def initialize(name:, type:, description:, required: false) = super
  end
  Endpoint = Data.define(:method, :path, :title, :description, :params, :body, :response, :write, :anchor)
  Resource = Data.define(:key, :name, :intro, :fields, :example, :endpoints)

  def f(name, type, description, required: false) = Field.new(name: name, type: type, description: description, required: required)

  def ep(method, path, title, description, params: [], body: [], response: nil, write: method != "GET")
    Endpoint.new(method: method, path: path, title: title, description: description, params: params, body: body, response: response,
                 write: write, anchor: title.parameterize)
  end

  PAGING = [ f("limit", "integer", "Up to 200 a page, 50 by default."), f("after", "string", "The last page's `next`, for the page after it.") ].freeze
  EMBED_VIEW = f("embed_view", "string", "Which ticket widget embed_html holds: link, button, single (the default), dates, tickets, full, or box-office.")

  SHOW_EXAMPLE = {
    id: 4812, production: { id: 77, name: "Late Night Sketch" }, name: nil, event_type: "show",
    starts_at: "2026-12-05T20:00:00-06:00", ends_at: "2026-12-05T21:30:00-06:00",
    venue: { location_id: 3, name: "The Basement", room: "Main room", address1: "1820 W Chicago Ave", city: "Chicago", state: "IL", postal_code: "60622" },
    online: false, status: "on_sale", seats_left: 18, capacity: 68, fees: "buyer", sales_open_at: nil, sales_close_at: nil,
    ticket_types: [ { id: 912, name: "General", price_cents: 2000, all_in_cents: 2350, seats_left: 10, admits: 1, sold_where: "everywhere", hidden: false, on_sale: true },
                    { id: 913, name: "Front row", price_cents: 3000, all_in_cents: 3450, seats_left: 0, admits: 1, sold_where: "everywhere", hidden: false, on_sale: true } ],
    url: "https://cocoscout.com/tickets/the-basement/late-night-sketch-dec-5-8pm",
    embed_html: "<div data-cocoscout-tickets=\"the-basement\" data-event=\"late-night-sketch-dec-5-8pm\"></div>…",
    embed_key: "dec-5", poster_url: "https://cocoscout.com/rails/active_storage/…/poster.jpg", tagline: "New sketches every week",
    description: "Twelve sketches, one rule: nothing older than a week.", own: [],
    course_id: nil, updated_at: "2026-12-01T14:02:11-06:00"
  }.freeze

  ORDER_EXAMPLE = {
    id: 99120, code: "K7Q2", status: "paid", show_id: 4812, channel: "api", paid_where: "cocoscout",
    buyer: { name: "Jordan Lee", email: "jordan@example.com", follows: true },
    subtotal_cents: 4000, discount_cents: 500, tax_cents: 0, fees_cents: 650, total_cents: 4150, refunded_cents: 0,
    discount_code: "SKETCH5", sold_through_api: true, paid_at: "2026-12-01T14:06:40-06:00", created_at: "2026-12-01T14:00:02-06:00",
    url: "https://cocoscout.com/tickets/orders/…",
    tickets: [ { code: "T9XK2M", status: "valid", ticket_type: { id: 912, name: "General" }, show_id: 4812, holder_name: "Jordan Lee", price_cents: 2000,
                 url: "https://cocoscout.com/tickets/v/T9XK2M" } ]
  }.freeze

  TICKET_TYPE_ROWS = [ { name: "General", price_cents: 2000, quantity: 60 }, { name: "Front row", price_cents: 3000, quantity: 8 } ].freeze

  PRODUCTION_TICKETING_EXAMPLE = {
    production_id: 77, selling: true, fees: "buyer", fees_from: "box_office", opens_days_before: nil, closes_minutes_before: 0, max_per_order: 8,
    ticket_types: [ { id: 901, name: "General", description: nil, price_cents: 2000, quantity: 60, hidden: false, sold_where: "everywhere" } ],
    shows_on_sale: 4, url: "https://cocoscout.com/tickets/the-basement/late-night-sketch"
  }.freeze

  BOX_OFFICE_EXAMPLE = {
    open: true, slug: "the-basement", url: "https://cocoscout.com/tickets/the-basement", fees: "buyer", price_display: "all_in", max_per_order: 8,
    support_email: "boxoffice@example.com", welcome_line: "Comedy every night, downstairs.", reminder_days_before: 1,
    refund_policy: "window", refund_window_hours: 24, refund_policy_note: nil,
    tax: { collected: true, exempt: false, included_in_price: false, rates: [ { name: "Chicago amusement tax", percent: 9.0 } ] }
  }.freeze

  DATE_CHANGE_EXAMPLE = {
    id: 311, kind: "cancel", status: "done", done: [ "1 date canceled, ticket sales stopped" ], problems: [],
    url: "https://cocoscout.com/manage/changes/311", refunding_orders: 0, refunding_cents: 0
  }.freeze

  SALES_REPORT_EXAMPLE = {
    from: "2026-12-01", to: "2026-12-31", basis: "sale", group_by: "week",
    summary: { tickets: 212, comps: 14, orders: 118, gross_cents: 438_000, products_cents: 12_000, tax_cents: 39_420, cocoscout_fee_cents: 10_600, card_fee_cents: 14_950,
               fees_paid_by_buyers_cents: 25_550, refunded_cents: 4_300, net_cents: 445_700, sold_elsewhere: 9, sold_elsewhere_cents: 13_500 },
    by_show: [ { show_id: 4812, production: { id: 77, name: "Late Night Sketch" }, starts_at: "2026-12-05T20:00:00-06:00", tickets: 42, comps: 6, sold_elsewhere: 4,
                 gross_cents: 98_700, sold_elsewhere_cents: 6_000, products_cents: 0, refunded_cents: 0, net_cents: 93_120 } ],
    by_date: [ { from: "2026-12-01", to: "2026-12-05", orders: 31, tickets: 58, comps: 6, gross_cents: 121_000, products_cents: 4_000, tax_cents: 10_890,
                 fee_cents: 0, refunded_cents: 0, net_cents: 125_000 } ],
    by_ticket_type: [ { name: "General", tickets: 180, gross_cents: 360_000 } ],
    by_channel: [ { channel: "online", orders: 96, tickets: 170, gross_cents: 351_000 }, { channel: "api", orders: 12, tickets: 22, gross_cents: 44_000 } ]
  }.freeze

  def resources
    @resources ||= [
      Resource.new(
        key: "organization", name: "Organization", intro: "The organization the key belongs to, and the key itself.",
        fields: [ f("name", "string", "The organization's name."), f("time_zone", "string", "Every time in the API is in this zone."),
                  f("box_office_url", "string or null", "The public box office, when it's open."), f("pro", "boolean", "Whether it's on Pro."),
                  f("key", "object", "This key's name, access (read or write), and mode (live or test).") ],
        example: { id: 3, name: "The Basement", time_zone: "Central Time (US & Canada)", box_office_url: "https://cocoscout.com/tickets/the-basement", pro: true,
                   key: { name: "Our website", access: "write", mode: "live" } },
        endpoints: [ ep("GET", "/organization", "Get the organization", "Who the key belongs to. A good first call.") ]
      ),
      Resource.new(
        key: "box-office", name: "Box office",
        intro: "The box office itself: whether it's open, its address, and what every production and date uses unless it says otherwise. Buyers can only pay while it's open.",
        fields: [ f("open", "boolean", "Whether buyers can reach it and pay."), f("slug", "string", "Its address: cocoscout.com/tickets/<slug>."),
                  f("fees", "string", "buyer when buyers pay the fees on top of the price; organization when they come out of your sales. A production or a date can say otherwise."),
                  f("price_display", "string", "all_in shows prices with taxes and fees in them; base shows the ticket's own price."),
                  f("max_per_order", "integer", "The most tickets in one order, from 1 to 100."), f("support_email", "string or null", "Where buyers write."),
                  f("welcome_line", "string or null", "The one line under the box office's name."),
                  f("reminder_days_before", "integer or null", "Days before a show that buyers get their reminder. Null sends none."),
                  f("refund_policy, refund_window_hours, refund_policy_note", "string, integer, string", "The refund policy buyers see at checkout."),
                  f("tax", "object", "The tax on tickets: whether it's collected, whether it's in the price, and its rates. Read-only here; set it in Money settings.") ],
        example: BOX_OFFICE_EXAMPLE,
        endpoints: [ ep("GET", "/box_office", "Get the box office", "Its settings.", response: BOX_OFFICE_EXAMPLE),
                     ep("PUT", "/box_office", "Change the box office", "Any of its settings, except the tax. Only what you send changes.",
                        body: [ f("open", "boolean", "true opens it; false closes it."), f("slug", "string", "Its address."), f("fees", "string", "buyer or organization."),
                                f("price_display", "string", "all_in or base."), f("max_per_order", "integer", "From 1 to 100."), f("support_email", "string", "Where buyers write."),
                                f("welcome_line", "string", "Up to 160 characters."), f("reminder_days_before", "integer", "From 1 to 30, or null for none."),
                                f("refund_policy, refund_window_hours, refund_policy_note", "string, integer, string", "The refund policy.") ],
                        response: BOX_OFFICE_EXAMPLE) ]
      ),
      Resource.new(
        key: "locations", name: "Locations", intro: "Venues and their rooms. Shows name a location and, often, a room.",
        fields: [ f("name", "string", "The location's name."), f("address1, address2, city, state, postal_code", "string", "Its address."),
                  f("rooms", "array", "Each room's id, name, and capacity."), f("archived", "boolean", "No longer used.") ],
        example: { id: 3, name: "The Basement", address1: "1820 W Chicago Ave", address2: nil, city: "Chicago", state: "IL", postal_code: "60622", archived: false,
                   rooms: [ { id: 7, name: "Main room", capacity: 68 } ] },
        endpoints: [ ep("GET", "/locations", "List locations", "Every location, with its rooms.", params: PAGING),
                     ep("GET", "/locations/{id}", "Get a location", "One location."),
                     ep("POST", "/locations", "Add a location", "A new place, with its rooms. Without rooms, it gets one named Main room.",
                        body: [ f("name", "string", "Its name.", required: true), f("address1", "string", "Its street address.", required: true),
                                f("city", "string", "Its city.", required: true), f("state", "string", "Its state.", required: true),
                                f("postal_code", "string", "Its postal code.", required: true), f("address2", "string", "A second address line."),
                                f("rooms", "array", "Each with a name and a capacity.") ]),
                     ep("PATCH", "/locations/{id}", "Change a location", "Its name, address, or rooms. A room with an id is changed; one without is added. archived: true stops it being offered.",
                        body: [ f("name", "string", "Its name."), f("address1, address2, city, state, postal_code", "string", "Its address."),
                                f("rooms", "array", "Each with an id (to change one) or without (to add one), a name, and a capacity."), f("archived", "boolean", "No longer used.") ]) ]
      ),
      Resource.new(
        key: "productions", name: "Productions", intro: "A production is the show itself, like Late Night Sketch. Its dates are shows.",
        fields: [ f("name", "string", "The production's name."), f("tagline", "string or null", "The one line under its name."),
                  f("description", "string or null", "Plain text, with description_html beside it."),
                  f("poster_url", "string or null", "The poster, large."), f("first_show_at, last_show_at", "string or null", "Its first and last dates that aren't canceled."),
                  f("archived", "boolean", "Archived in CocoScout."),
                  f("embed_html", "string or null", "A single show card for the whole run, ready to paste into a web page: the next date on sale and a Buy tickets button. embed_view picks another widget. Add data-button-color, data-background-color, data-heading-color, or data-text-color to it for colors of its own. Null when it isn't set up to sell tickets.") ],
        example: { id: 77, name: "Late Night Sketch", tagline: "New sketches every week", description: "Twelve sketches, one rule: nothing older than a week.", poster_url: "https://cocoscout.com/rails/active_storage/…",
                   archived: false, first_show_at: "2026-12-05T20:00:00-06:00", last_show_at: "2026-12-26T20:00:00-06:00",
                   embed_html: "<div data-cocoscout-tickets=\"the-basement\" data-event=\"late-night-sketch\"></div>…", updated_at: "2026-11-20T10:00:00-06:00" },
        endpoints: [ ep("GET", "/productions", "List productions", "Productions that aren't archived. archived=true lists archived ones, archived=all lists both.",
                        params: [ f("archived", "string", "true or all."), EMBED_VIEW ] + PAGING),
                     ep("GET", "/productions/{id}", "Get a production", "One production.", params: [ EMBED_VIEW ]),
                     ep("POST", "/productions", "Create a production", "A new production. Start it selling with PUT /productions/{id}/ticketing.",
                        body: [ f("name", "string", "Its name.", required: true), f("tagline", "string", "The one line under its name."), f("description", "string", "What it is.") ]),
                     ep("PATCH", "/productions/{id}", "Change a production", "Its name, tagline, or description.",
                        body: [ f("name", "string", "Its name."), f("tagline", "string", "The one line under its name."), f("description", "string", "What it is.") ]),
                     ep("GET", "/productions/{id}/ticketing", "Get a production's ticketing", "Whether it sells on CocoScout, its ticket types (each with pricing, and for Pay what you can minimum_cents and pay_what_you_can), and who pays the fees.",
                        response: PRODUCTION_TICKETING_EXAMPLE),
                     ep("PUT", "/productions/{id}/ticketing", "Set up a production's ticketing",
                        "Starts the production selling on CocoScout: every upcoming date of it is listed with these ticket types, and the box office opens if it wasn't yet. Sent again, it changes what's there. Ticket types are matched by name: a new name is added, and a known one is changed.",
                        body: [ f("ticket_types", "array", "Each with name, price_cents, and quantity (left out, no limit). Required the first time. For Pay what you can, send one, with pricing: \"pay_what_you_can\" and minimum_cents (0 for no minimum) in place of price_cents; the box office must allow it in Ticketing settings."),
                                f("fees", "string", "buyer or organization. Null uses the box office's."),
                                f("opens_days_before", "integer", "Sales open this many days before each date. 0 or null opens them as soon as a date is added."),
                                f("closes_minutes_before", "integer", "Online sales close this many minutes before showtime."),
                                f("max_per_order", "integer", "The most tickets in one order. Null uses the box office's."),
                                f("selling", "boolean", "false stops the production selling. Refused once tickets are sold: close its dates' sales instead.") ],
                        response: PRODUCTION_TICKETING_EXAMPLE) ]
      ),
      Resource.new(
        key: "shows", name: "Shows",
        intro: "A show is one date of a production: Late Night Sketch on Friday, December 5 at 8 PM. It carries what's on sale for that date, its ticket types with their all-in prices, and how many seats are left. Seats left are counted live, including seats held in open checkouts. Show a buyer all_in_cents: it's what they pay, fees and tax included. You can add dates here, and move or cancel a date with no cast, staff, contract, people signed up, or students. Any other date is moved or canceled in CocoScout, where each of them is notified.",
        fields: [ f("production", "object", "The production's id and name."), f("starts_at, ends_at", "string", "ISO 8601, in the organization's time zone."),
                  f("venue", "object or null", "Location, room, and address. Null for an online show."),
                  f("status", "string", "on_sale, sold_out, scheduled, draft, paused, door_only, not_ticketed, past, or canceled."),
                  f("seats_left, capacity", "integer or null", "Across every ticket type. Null when there's no limit."),
                  f("ticket_types", "array", "Each with id, name, pricing, price_cents, all_in_cents, and seats_left. Hidden types appear only with a read-and-write key. all_in_cents is null for a Pay what you can type on a page that adds taxes and fees to the amount chosen. pricing is fixed or pay_what_you_can: a Pay what you can ticket's price_cents and all_in_cents are its minimum (0 with none), and pay_what_you_can gives minimum_cents, amounts_cents (the amounts buyers choose from), and another_amount (whether they may enter their own)."),
                  f("fees", "string or null", "Who pays the fees on this date: buyer or organization. Its own, or its production's, or the box office's."),
                  f("sales_open_at, sales_close_at", "string or null", "When online sales open and close, when the date has a set time for either."),
                  f("url", "string or null", "The show's page on your box office."),
                  f("embed_html", "string or null", "A single show card for this date, ready to paste into a web page: its date, time, and a Buy tickets button. embed_view picks another widget. Add data-button-color, data-background-color, data-heading-color, or data-text-color to it for colors of its own; it starts in your ticket page colors."),
                  f("embed_key", "string or null", "The date as embed.js's data-date and short links write it, like dec-5."),
                  f("poster_url", "string or null", "The poster this date goes by, large: its own, or its production's when it has none."),
                  f("tagline, description", "string or null", "The tagline and description this date goes by: its own, or its production's when it has none."),
                  f("own", "array", "Which of tagline, description, and poster are this date's own. Empty when it uses its production's for all three.") ],
        example: SHOW_EXAMPLE,
        endpoints: [
          ep("GET", "/shows", "List shows", "Your performances, soonest first: shows and anything with tickets. With no filters, every show from today on.",
             params: [ f("from, to", "date", "Shows on or after from, and on or before to. from=all includes past shows."),
                       f("production_id", "integer", "One production's dates."), f("status", "string", "For example on_sale, for a \"Buy tickets\" list."),
                       f("event_type", "string", "all includes rehearsals and meetings."), f("include_canceled", "boolean", "Include canceled dates."),
                       f("updated_since", "time", "Only shows changed since then, for keeping a copy in sync."), EMBED_VIEW ] + PAGING,
             response: { data: [ SHOW_EXAMPLE ], has_more: false, next: nil }),
          ep("GET", "/shows/{id}", "Get a show", "One date.", params: [ EMBED_VIEW ], response: SHOW_EXAMPLE),
          ep("GET", "/shows/{id}/sales", "A show's sales", "Sold, comps, sold elsewhere, checked in, and money, by ticket type. Each type carries its pricing, and a Pay what you can type its average_paid_cents.",
             response: { show_id: 4812, ticketed: true, capacity: 68, sold: 42, paid: 36, comps: 6, sold_elsewhere: 4, checked_in: 0, gross_cents: 98700, net_cents: 93120,
                         tax_cents: 0, refunded_cents: 0, by_channel: { online: 31, embed: 5, comp: 6 },
                         ticket_types: [ { id: 912, name: "General", sold: 38, comps: 6, sold_elsewhere: 4, seats_left: 10, gross_cents: 76000 } ] }),
          ep("POST", "/shows", "Add a show",
             "A new date for a production. If the production's ticketing includes it, it goes on sale with the production's ticket types and schedule. With production, location, and ticketing, one call makes everything a new show needs: all of it happens, or none of it.",
             body: [ f("production_id", "integer", "Whose date it is. Or production.", required: true), f("starts_at", "time", "When it starts.", required: true),
                     f("production", "object", "Instead of production_id: { name }. A production of that name is used, or made."),
                     f("duration_minutes", "integer", "How long it runs. Left out, as long as the production's latest date."),
                     f("location_id", "integer", "Where. Left out, the same place and room as the production's latest date."), f("room_id", "integer", "Which room at that location."),
                     f("location", "object", "Instead of location_id: { name, address1, city, state, postal_code }. A location of that name is used, or made."),
                     f("online", "boolean", "true for a date that happens online, with no location."),
                     f("name", "string", "A name for this date, if it has its own."), f("event_type", "string", "show unless it's something else."),
                     f("ticketing", "object", "{ status, fees, ticket_types }. status is on_sale (the default), draft, paused, or closed. For a production that isn't selling yet, ticket_types and fees set it up, which lists every upcoming date of it. For one that is, ticket types that differ from the production's become this date's own.") ]),
          ep("PUT", "/shows/{id}/ticketing", "Change a show's sales", "Pause, resume, or close sales (sold at the door only), switch the date to its own prices, or give it its own fees and sales window.",
             body: [ f("status", "string", "on_sale, paused, or closed."), f("own_prices", "boolean", "true gives the date its own ticket types; false goes back to the production's."),
                     f("fees", "string", "buyer or organization. Null uses the production's."),
                     f("sales_open_at, sales_close_at", "time", "When this date's online sales open and close. Null uses the production's schedule."),
                     f("max_per_order", "integer", "The most tickets in one order for this date.") ]),
          ep("POST", "/shows/{id}/move", "Move a show",
             "To a new time or place. The date moves in place, so every ticket goes with it, and its buyers are emailed the new time and place. Only for a date with no cast, staff, contract, people signed up, or students: any other date is moved in CocoScout, where each of them is notified (change_in_cocoscout).",
             body: [ f("starts_at", "time", "When it starts now."), f("duration_minutes", "integer", "How long it runs now."),
                     f("location_id", "integer", "Where it is now."), f("room_id", "integer", "Which room."),
                     f("email_buyers", "boolean", "false leaves the buyers for you to notify. They stay listed on the show's page in CocoScout until they're notified."),
                     f("note_to_buyers", "string", "A paragraph of your own in the email, such as the reason. Plain text, up to 500 characters. It is added after the line that says what changed; the rest of the email stays as your organization has it.") ],
             response: { show: SHOW_EXAMPLE, change: DATE_CHANGE_EXAMPLE.merge(kind: "move", done: [ "Moved to Sat, Dec 13, 7:00 PM", "3 buyers emailed" ]).except(:refunding_orders, :refunding_cents) }),
          ep("POST", "/shows/{id}/cancel", "Cancel a show",
             "Canceling a date through the API refunds every buyer who paid by card through CocoScout, in full, and emails each of them that the date is canceled and what was refunded. It always does both: there is no way to cancel through the API without the refunds or without the emails, and a refund can't be taken back. Ticket sales stop, pass holders get their credits back, and comps are canceled. With cards to refund, the answer is 202 and the refunds follow (show.canceled, then order.refunded for each). A test key refunds and emails nobody: it is told how many orders and how much would be refunded, so try a cancel with a test key first. Only for a date with no cast, staff, contract, people signed up, or students (change_in_cocoscout).",
             body: [ f("note_to_buyers", "string", "A paragraph of your own in the email, such as the reason. Plain text, up to 500 characters. It is added after the line that says what changed; the rest of the email stays as your organization has it.") ],
             response: { show: SHOW_EXAMPLE.merge(status: "canceled"), change: DATE_CHANGE_EXAMPLE }),
          ep("PUT", "/shows/{id}/sold_elsewhere", "Record sales elsewhere", "Tickets another site sold for this date, by ticket type. The whole truth for that site: a type left out sold nothing there. Feeds that site's row in Show Financials.",
             body: [ f("source", "string", "One of your ticket sources by name, like Hot Tix (or source_id)."),
                     f("ticket_types", "array", "Each with ticket_type_id, tickets, and amount_cents.", required: true) ])
        ]
      ),
      Resource.new(
        key: "reports", name: "Reports",
        intro: "Ticket sales for a stretch of time, as Ticketing → Reports has them: the totals, then the same money by show, by date, by ticket type, and by where the orders came from.",
        fields: [ f("summary", "object", "The totals: tickets, comps, orders, gross_cents (ticket sales before tax and fees), tax_cents, the fees, refunded_cents, and net_cents (what the organization keeps)."),
                  f("by_show", "array", "Each show with sales in the stretch, soonest first."),
                  f("by_date", "array", "The stretch a day, a week, or a month at a time, empty ones too. A week starts on Sunday."),
                  f("by_ticket_type", "array", "Ticket types by name."), f("by_channel", "array", "Where the orders came from: online, embed, api, door_cash, door_card, door_tap, comp…") ],
        example: SALES_REPORT_EXAMPLE,
        endpoints: [ ep("GET", "/reports/ticket_sales", "Ticket sales report", "With no dates, this month so far. Up to 366 days at a time.",
                        params: [ f("from, to", "date", "The first and last day."), f("basis", "string", "sale (the default) counts each order on the day it was paid; event counts it on the day of its show."),
                                  f("group_by", "string", "day (the default), week, or month, for by_date."), f("production_id", "integer", "One production's shows.") ],
                        response: SALES_REPORT_EXAMPLE) ]
      ),
      Resource.new(
        key: "ticket-types", name: "Ticket types",
        intro: "Ticket types live on a production's ticketing, so every date that follows it gets them, or on one date with its own prices. Never one ticket at a time.",
        fields: [ f("name", "string", "General, Front row."), f("pricing", "string", "fixed, or pay_what_you_can: one ticket, and each buyer chooses what they pay."),
                  f("price_cents", "integer", "Before fees and tax. For Pay what you can, the minimum (0 with none), also given as minimum_cents."), f("quantity", "integer or null", "Seats, or null for no limit."),
                  f("hidden", "boolean", "Shown only with its unlock code."), f("sold_where", "string", "everywhere, online, or door.") ],
        example: { id: 912, name: "General", pricing: "fixed", price_cents: 2000, quantity: 60, hidden: false, sold_where: "everywhere", archived: false, production_id: 77, show_id: nil },
        endpoints: [
          ep("POST", "/ticket_types", "Add a ticket type", "To a production (production_id) or to a date with its own prices (show_id). A date is priced one way: with pricing: \"pay_what_you_can\", the production or date is priced Pay what you can, its one ticket is returned, and its fixed-price types are put away (they come back when you add a fixed-price type or delete the Pay what you can ticket). Dates that have sold keep their way. The amounts buyers choose from are set in Ticketing settings.",
             body: [ f("production_id or show_id", "integer", "Where it goes.", required: true), f("name", "string", "Its name.", required: true),
                     f("price_cents", "integer", "Its price.", required: true), f("pricing", "string", "fixed (the default) or pay_what_you_can."),
                     f("minimum_cents", "integer", "Pay what you can only: 0 for no minimum, or 100 ($1.00) or more. Takes the place of price_cents."),
                     f("quantity", "integer", "Seats."), f("description", "string", "What it includes."),
                     f("hidden", "boolean", "Shown only with unlock_code."), f("unlock_code", "string", "The code that shows it."),
                     f("min_per_order, max_per_order", "integer", "Limits per order."), f("sells_at", "string", "everywhere, online, or door.") ]),
          ep("PATCH", "/ticket_types/{id}", "Change a ticket type", "Any of the fields above but pricing, which a type keeps. A new price applies to sales from now on."),
          ep("DELETE", "/ticket_types/{id}", "Remove a ticket type", "Gone, or archived when tickets were sold on it (they keep their type).")
        ]
      ),
      Resource.new(
        key: "checkouts", name: "Checkouts",
        intro: "How a ticket the buyer pays for is sold: hold the seats for ten minutes and send the buyer to checkout_url, CocoScout's own checkout page, where they pay. Card numbers never pass through the API. Open the link in a new tab, or over your own page with CocoScout.checkout(checkout_token) from embed.js. One key can hold up to 50 tickets in open checkouts at once, and the box office has to be open. A test key's checkout_url opens a sample checkout page that holds nothing and charges nothing.",
        fields: [ f("status", "string", "holding, then paid (or expired)."), f("expires_at", "string or null", "When the hold ends."),
                  f("checkout_url", "string or null", "Where the buyer pays, while holding."), f("checkout_token", "string", "For CocoScout.checkout() on your page."),
                  f("…", "", "And everything an order has.") ],
        example: ORDER_EXAMPLE.merge(status: "holding", expires_at: "2026-12-01T14:10:02-06:00", checkout_token: "k3F9…", checkout_url: "https://cocoscout.com/tickets/checkout/k3F9…", paid_at: nil),
        endpoints: [
          ep("POST", "/checkouts", "Start a checkout", "Holds the seats and prices everything: discount, tax, and fees.",
             body: [ f("show_id", "integer", "Which date.", required: true),
                     f("tickets", "array", "Each with ticket_type_id and quantity. A Pay what you can ticket may carry amount_cents, what the buyer pays for each ticket, at or above the minimum. Without it the buyer chooses on the checkout page, the response says amount_to_choose: true, and total_cents counts the minimum until then.", required: true),
                     f("discount_code", "string", "A code to apply. Never applies to Pay what you can."), f("buyer", "object", "name and email, to fill in the checkout page.") ],
             response: ORDER_EXAMPLE.merge(status: "holding", expires_at: "2026-12-01T14:10:02-06:00", checkout_token: "k3F9…", checkout_url: "https://cocoscout.com/tickets/checkout/k3F9…", paid_at: nil)),
          ep("GET", "/checkouts/{id}", "Get a checkout", "Whether it's still holding, paid, or expired. Or listen for order.paid and checkout.expired.")
        ]
      ),
      Resource.new(
        key: "orders", name: "Orders",
        intro: "One purchase for one show, and every cent of it. Comps, door sales, and sales paid elsewhere are orders too.",
        fields: [ f("code", "string", "Short, for reading out at the door."), f("status", "string", "paid, refunded, partially_refunded, exchanged, or canceled."),
                  f("channel", "string", "online, embed, api (a checkout started through the API), door_cash, door_card, door_tap, comp, pass, door_pass, group, or elsewhere."),
                  f("paid_where", "string", "cocoscout, cash, elsewhere, or free."), f("buyer", "object", "name, email, phone, and whether they follow you."),
                  f("subtotal_cents … total_cents", "integer", "Every cent: subtotal, discount, tax, fees, total, refunded."), f("tickets", "array", "Its tickets.") ],
        example: ORDER_EXAMPLE,
        endpoints: [
          ep("GET", "/orders", "List orders", "Orders, oldest first. Holds that were never paid aren't listed.",
             params: [ f("show_id", "integer", "One show's."), f("status", "string", "paid, refunded…"), f("channel", "string", "online, api, comp, elsewhere…"),
                       f("email", "string", "The buyer's email."), f("q", "string", "Part of the buyer's name."), f("from, to", "time", "When they were made."),
                       f("updated_since", "time", "Changed since then.") ] + PAGING),
          ep("GET", "/orders/{id}", "Get an order", "By id, or by its code (K7Q2).", response: ORDER_EXAMPLE),
          ep("POST", "/orders", "Record a sale paid elsewhere", "Tickets another register or box office already took the money for. Real tickets with QR codes that take seats and get emailed; no money moves through CocoScout, so there's no CocoScout fee and no card fees.",
             body: [ f("paid", "string", "Must be \"elsewhere\".", required: true), f("show_id", "integer", "Which date.", required: true),
                     f("tickets", "array", "Each with ticket_type_id and quantity. A Pay what you can ticket must carry price_cents, what the buyer paid for each ticket.", required: true), f("buyer", "object", "name and email."),
                     f("email_tickets", "boolean", "Email the tickets to the buyer (default true)."), f("note", "string", "For your records.") ]),
          ep("GET", "/orders/{id}/refund_quote", "Quote a refund", "What a refund would give back, and whether it's within your refund policy.",
             params: [ f("ticket_codes", "array", "Only these tickets."), f("keep_fees", "boolean", "Give back price and tax only.") ]),
          ep("POST", "/orders/{id}/refunds", "Refund an order", "Back to the buyer's card, under the same rules as CocoScout's refund button. A test key gets the quote and nothing more.",
             body: [ f("ticket_codes", "array", "Only these tickets."), f("keep_fees", "boolean", "Give back price and tax only."),
                     f("reason", "string", "For your records."), f("outside_policy", "boolean", "Refund even outside the policy.") ]),
          ep("POST", "/orders/{id}/move", "Move tickets", "To another date of the same production that's on sale. The buyer keeps their payment and gets new tickets.",
             body: [ f("show_id", "integer", "The date they move to.", required: true), f("ticket_codes", "array", "Only these tickets."),
                     f("email_buyer", "boolean", "Email the new tickets (default true).") ])
        ]
      ),
      Resource.new(
        key: "tickets", name: "Tickets", intro: "One admission each, by the code in its QR. Listed for one show, it's the guest list.",
        fields: [ f("code", "string", "What the door scans."), f("status", "string", "valid, checked_in, refunded, void, or exchanged."),
                  f("ticket_type", "object", "Its type's id and name."), f("pricing", "string", "fixed or pay_what_you_can; price_cents is then what this buyer chose to pay."), f("holder_name", "string", "Whose it is."), f("holder_email", "string", "The email of whoever holds it, once it was transferred to someone else or sent as a gift."), f("transferred", "boolean", "Whether someone other than the buyer holds it."), f("checked_in_at", "string or null", "When it was used.") ],
        example: ORDER_EXAMPLE[:tickets].first.merge(order_code: "K7Q2"),
        endpoints: [
          ep("GET", "/tickets", "List tickets", "Tickets held (valid or checked in) unless status says otherwise.",
             params: [ f("show_id", "integer", "One show's guest list."), f("checked_in", "boolean", "Only those in, or not in."), f("status", "string", "Another status."),
                       f("updated_since", "time", "Changed since then.") ] + PAGING),
          ep("GET", "/tickets/{code}", "Get a ticket", "One ticket by its code."),
          ep("POST", "/tickets/{code}/check_in", "Check a ticket in", "The same answers the door phone gets: admitted, already, wrong_show, or not_valid.",
             response: { result: "admitted", message: "Admitted — General", ticket: ORDER_EXAMPLE[:tickets].first.merge(status: "checked_in", checked_in_at: "2026-12-05T19:41:00-06:00") }),
          ep("DELETE", "/tickets/{code}/check_in", "Take a check-in back", "For a ticket checked in by mistake.")
        ]
      ),
      Resource.new(
        key: "comps", name: "Comps", intro: "Free tickets with the usual email and QR codes, counted against the date's comps.",
        fields: [ f("guests", "array", "Who gets them.") ], example: { data: [ ORDER_EXAMPLE.merge(channel: "comp", paid_where: "free", total_cents: 0) ] },
        endpoints: [ ep("POST", "/comps", "Issue comps", "One order per guest. All of them are issued, or none.",
                        body: [ f("show_id", "integer", "Which date.", required: true),
                                f("guests", "array", "Each with name, email, ticket_type_id, and quantity.", required: true),
                                f("email_tickets", "boolean", "Email them (default true)."), f("note", "string", "For your records.") ]) ]
      ),
      Resource.new(
        key: "passes", name: "Passes", intro: "Punch cards, seasons, and multi-show passes.",
        fields: [ f("kind", "string", "dated, punch_card, or season."), f("status", "string", "draft, on_sale, or closed."), f("price_cents, all_in_cents", "integer", "Its price."),
                  f("credits", "integer or null", "Admissions it holds."), f("sold, left", "integer", "Sold so far, and left to sell.") ],
        example: { id: 14, name: "Five-show punch card", kind: "punch_card", status: "on_sale", price_cents: 8000, all_in_cents: 8650, credits: 5, sold: 31, left: nil, url: "https://cocoscout.com/tickets/the-basement/passes/five-show" },
        endpoints: [ ep("GET", "/passes", "List passes", "Every pass.", params: [ f("status", "string", "on_sale…") ] + PAGING), ep("GET", "/passes/{id}", "Get a pass", "One pass.") ]
      ),
      Resource.new(
        key: "products", name: "Products", intro: "Things sold with tickets: a program, a bottle for the table.",
        fields: [ f("price_cents", "integer", "Its standard price."), f("sold", "integer", "Sold so far.") ],
        example: { id: 5, name: "Champagne for the table", description: nil, price_cents: 4000, sold: 12, archived: false },
        endpoints: [ ep("GET", "/products", "List products", "Every product.", params: PAGING) ]
      ),
      Resource.new(
        key: "discount-codes", name: "Discount codes", intro: "Codes buyers enter at checkout, for one show, a production, or everything.",
        fields: [ f("code", "string", "What buyers type."), f("kind", "string", "fixed (amount_cents off) or percent."), f("applies_to", "object or string", "show_id, production_id, or everything."),
                  f("max_uses, min_tickets", "integer or null", "Limits."), f("uses", "integer", "Paid orders that used it.") ],
        example: { id: 31, code: "SKETCH5", kind: "fixed", amount_cents: 500, percent: nil, applies_to: { production_id: 77 }, ticket_type_ids: nil, max_uses: 30, min_tickets: nil,
                   starts_at: nil, ends_at: nil, active: true, uses: 4 },
        endpoints: [
          ep("GET", "/discount_codes", "List codes", "Every code.", params: [ f("active", "boolean", "Only on, or off.") ] + PAGING),
          ep("GET", "/discount_codes/{id}", "Get a code", "One code."),
          ep("POST", "/discount_codes", "Make a code", "A new code.",
             body: [ f("code", "string", "What buyers type.", required: true), f("kind", "string", "fixed or percent.", required: true),
                     f("amount_cents or percent", "number", "How much off.", required: true), f("show_id or production_id", "integer", "What it's for; leave out for everything."),
                     f("ticket_type_ids", "array", "Only these types."), f("max_uses, min_tickets", "integer", "Limits."), f("starts_at, ends_at", "time", "When it works.") ]),
          ep("PATCH", "/discount_codes/{id}", "Change a code", "Any of the fields above, plus active."),
          ep("DELETE", "/discount_codes/{id}", "Remove a code", "Deleted when nobody used it; turned off when someone did, so their orders keep it.")
        ]
      ),
      Resource.new(
        key: "courses", name: "Courses", intro: "A run of classes sold as one registration. Students keep a CocoScout account, so they register on CocoScout's page.",
        fields: [ f("status", "string", "open, closed, completed, or cancelled (draft with include_drafts)."), f("price_cents", "integer", "The regular price, before tax and fees."),
                  f("current_price_cents", "integer", "The price today, before tax and fees: the regular price, or a period's. For Pay what you can, the minimum."),
                  f("pricing", "string", "fixed, or pay_what_you_can: each student chooses what they pay, and pay_what_you_can gives minimum_cents, amounts_cents, and another_amount."),
                  f("current_price", "object", "Today's price with its name (null for the regular price) and the last day it holds (null for the regular price)."),
                  f("prices", "array", "Prices by period, each with a name, price_cents, and the days it holds for this run. Every other day costs price_cents. Empty for a Pay what you can course."),
                  f("fees", "string", "buyer when students pay our fee and card processing on top, organization when they come out of the price."),
                  f("student_pays_cents", "integer", "What a student pays today in all: the price, tax_cents, and fees_cents."),
                  f("spots_left", "integer or null", "Null for no limit. A seat held for someone offered it from the waitlist counts as taken."),
                  f("waitlist", "object", "Whether a full run is taking names for its waitlist, and how many people are waiting."),
                  f("head_start_until", "time or null", "While set, only people on the course's next run list can register."),
                  f("course_url", "string", "The course's own page, which stays up between runs and takes names for the next one."), f("sessions", "array", "Each class's show_id and time."), f("url", "string or null", "Where students register.") ],
        example: { id: 22, title: "Sketch 101", subtitle: "Write and perform your first sketch", production: { id: 80, name: "Classes" }, status: "open", instructor: "Dana Ortiz",
                   price_cents: 25000, current_price_cents: 22500, current_price: { name: "Early bird", price_cents: 22500, through: "2026-12-15" },
                   prices: [ { name: "Early bird", price_cents: 22500, from: nil, through: "2026-12-15" } ], fees: "buyer", student_pays_cents: 23254, tax_cents: 0, fees_cents: 754,
                   early_bird_price_cents: 22500, early_bird_until: "2026-12-15T23:59:59-06:00", capacity: 16, spots_left: 4,
                   accepting_registrations: true, head_start_until: nil, waitlist: { open: false, waiting: 0 }, course_url: "https://cocoscout.com/course/sketch-101", sessions: [ { show_id: 5101, starts_at: "2027-01-06T19:00:00-06:00", canceled: false } ], url: "https://cocoscout.com/c/SK101" },
        endpoints: [
          ep("GET", "/courses", "List courses", "Courses that aren't drafts or archived.", params: [ f("status", "string", "open…"), f("include_drafts", "boolean", "Drafts too.") ] + PAGING),
          ep("GET", "/courses/{id}", "Get a course", "One course."),
          ep("GET", "/courses/{id}/registrations", "List students", "Registrations: confirmed, cancelled, and refunded. Each carries pricing (fixed or pay_what_you_can) and price_name, which is Pay what you can when the student chose what to pay.", params: [ f("status", "string", "One status.") ] + PAGING),
          ep("POST", "/courses/{id}/checkouts", "Get a registration link", "Where a student registers and pays, and whether registration is open.")
        ]
      ),
      Resource.new(
        key: "mailing-lists", name: "Mailing lists", intro: "Your main list and its groups.",
        fields: [ f("main", "boolean", "The organization's main list."), f("followers", "integer", "How many still follow.") ],
        example: { id: 2, name: "The Basement", main: true, archived: false, followers: 1840 },
        endpoints: [ ep("GET", "/mailing_lists", "List mailing lists", "Every list.", params: PAGING), ep("GET", "/mailing_lists/{id}", "Get a list", "One list.") ]
      ),
      Resource.new(
        key: "followers", name: "Followers", intro: "People who asked to hear from you. Someone who unsubscribed is never added back, and a bounced address never gets email.",
        fields: [ f("status", "string", "subscribed, unsubscribed, bounced, or complained."), f("lists", "array", "The lists they're on."),
                  f("sources", "array", "Where they came from: checkout, manual, paste, contacts, api…") ],
        example: { id: 4410, name: "Pat Kim", email: "pat@example.com", status: "subscribed", lists: [ { id: 2, name: "The Basement" } ], followed_at: "2026-11-18T21:04:00-06:00",
                   unsubscribed_at: nil, sources: [ { kind: "checkout", production_id: 77, at: "2026-11-18T21:04:00-06:00" } ] },
        endpoints: [
          ep("GET", "/followers", "List followers", "Every follower.",
             params: [ f("mailing_list_id", "integer", "One list's."), f("status", "string", "subscribed…"), f("email", "string", "One address."), f("updated_since", "time", "Changed since then.") ] + PAGING),
          ep("GET", "/followers/{id}", "Get a follower", "One follower."),
          ep("POST", "/followers", "Add a follower", "To the main list, or the lists named. Each list says added, already, unsubscribed, suppressed, or invalid.",
             body: [ f("email", "string", "Their address.", required: true), f("name", "string", "Their name."), f("mailing_list_ids", "array", "Which lists.") ]),
          ep("POST", "/followers/{id}/unsubscribe", "Unsubscribe a follower", "Honor an unsubscribe from another tool.")
        ]
      ),
      Resource.new(
        key: "patrons", name: "Patrons", intro: "One record per person who purchased or gave, matched by email. The figures are worked out each night, so a sale made today shows tomorrow.",
        fields: [ f("emails", "array", "Every address this patron purchased under."), f("since", "time", "Their first purchase or gift."),
                  f("last_visit_at", "time", "The last date they attended."), f("dates_attended", "integer", "Dates with a ticket checked in."),
                  f("spent_cents", "integer", "Tickets, memberships, passes, and courses."), f("given_cents", "integer", "Donations."),
                  f("member", "boolean", "Holds a membership now."), f("subscriber", "boolean", "Holds season seats now."),
                  f("household_id", "integer", "Patrons with the same one are a household.") ],
        example: { id: 918, name: "Pat Kim", emails: [ "pat@example.com" ], phone: nil, since: "2026-03-02T19:12:00-06:00", last_visit_at: "2026-11-14T20:00:00-06:00",
                   tickets: 9, dates_attended: 4, spent_cents: 21_600, given_cents: 5_000, member: true, subscriber: false, household_id: nil },
        endpoints: [
          ep("GET", "/patrons", "List patrons", "Every patron.",
             params: [ f("email", "string", "The patron with this address."), f("q", "string", "Part of a name, email, or phone."), f("updated_since", "time", "Changed since then.") ] + PAGING),
          ep("GET", "/patrons/{id}", "Get a patron", "One patron.")
        ]
      ),
      Resource.new(
        key: "webhook-endpoints", name: "Webhook endpoints", intro: "Where your servers hear about things as they happen. Also set up in Organization settings → Integrations → Webhooks.",
        fields: [ f("url", "string", "https only."), f("events", "array or \"all\"", "Which events."), f("secret", "string", "Shown when it's made: check each delivery's signature with it.") ],
        example: { id: 9, url: "https://example.com/cocoscout", description: "Sales spreadsheet", events: [ "order.paid" ], mode: "live", enabled: true, secret: "whsec_…", created_at: "2026-11-25T10:00:00-06:00" },
        endpoints: [
          ep("GET", "/webhook_endpoints", "List webhook endpoints", "Every endpoint.", params: PAGING),
          ep("POST", "/webhook_endpoints", "Add a webhook endpoint", "A new address.",
             body: [ f("url", "string", "Where to send events.", required: true), f("events", "array", "Which events; leave out for all."), f("description", "string", "What it's for.") ]),
          ep("DELETE", "/webhook_endpoints/{id}", "Remove a webhook endpoint", "Stops sending there."),
          ep("POST", "/webhook_endpoints/{id}/test", "Send a test event", "A ping, delivered now.")
        ]
      )
    ]
  end

  GUIDES = [
    { slug: "sell-tickets-on-your-website", title: "Sell tickets on your website", lede: "A ticket button, a single show card, or a whole ticket picker on your own page, with checkout opening on top of it." },
    { slug: "keep-your-website-in-step", title: "Keep your website in step", lede: "A show's description, tagline and poster on your own site, changing when they change here." },
    { slug: "run-your-ticketing-from-your-own-tools", title: "Run your ticketing from your own tools", lede: "The box office, a place, a production, its dates, its prices, and its sales, without opening the Ticketing pages." },
    { slug: "nightly-sales-spreadsheet", title: "A nightly sales spreadsheet", lede: "Every show's numbers in your sheet, updated every morning." },
    { slug: "add-people-to-your-mailing-list", title: "Add people to your mailing list", lede: "Sign-ups from anywhere, onto your CocoScout lists." },
    { slug: "record-sales-from-another-register", title: "Record sales from another register", lede: "Tickets rung up elsewhere, as real CocoScout tickets." },
    { slug: "check-people-in-from-your-own-app", title: "Check people in from your own app", lede: "The door's answers, from any scanner." },
    { slug: "hear-about-sales-with-webhooks", title: "Hear about sales with webhooks", lede: "Signed events, delivered as things happen." },
    { slug: "try-it-with-test-keys", title: "Try it with test keys", lede: "Real answers, and nothing stays." }
  ].freeze

  TOPICS = [
    { key: "introduction", name: "Introduction" }, { key: "keys", name: "Keys and Pro" }, { key: "errors", name: "Errors" },
    { key: "limits", name: "Rate limits" }, { key: "paging", name: "Lists and paging" }, { key: "retries", name: "Retrying safely" },
    { key: "test-keys", name: "Test keys" }, { key: "webhooks", name: "Webhooks" }
  ].freeze

  # Each getting-started topic's partial, looked up rather than built from the address.
  TOPIC_PARTIALS = TOPICS.to_h { |t| [ t[:key], "developers/reference/#{t[:key].underscore}" ] }.freeze
  GUIDE_PARTIALS = GUIDES.to_h { |g| [ g[:slug], "developers/guides/#{g[:slug].underscore}" ] }.freeze

  def resource(key) = resources.find { |r| r.key == key }

  def topic(key) = TOPICS.find { |t| t[:key] == key }

  def endpoints = resources.flat_map(&:endpoints)

  # curl for an endpoint, with its body's required fields.
  def curl(endpoint)
    path = endpoint.path.gsub(/\{(\w+)\}/) { Regexp.last_match(1) == "code" ? "T9XK2M" : "4812" }
    lines = [ "curl#{" -X #{endpoint.method}" unless endpoint.method == 'GET'} #{BASE}#{path} \\", %(  -H "Authorization: Bearer cs_live_…") ]
    if endpoint.body.any?
      sample = endpoint.body.select(&:required).to_h { |field| [ field.name.split(/[ ,]/).first, sample_value(field) ] }
      lines[-1] += " \\"
      lines << %(  -H "Content-Type: application/json" \\) << %(  -H "Idempotency-Key: $(uuidgen)" \\)
      lines << "  -d '#{JSON.pretty_generate(sample).gsub("\n", "\n  ")}'"
    end
    lines.join("\n")
  end

  def sample_value(field)
    case field.name
    when /tickets/ then [ { ticket_type_id: 912, quantity: 2 } ]
    when /guests/ then [ { name: "Dana Ortiz", email: "dana@example.com", ticket_type_id: 912, quantity: 2 } ]
    when /ticket_types/ then [ { ticket_type_id: 912, tickets: 6, amount_cents: 9000 } ]
    when "paid" then "elsewhere"
    when "name" then "The Basement"
    when "address1" then "1820 W Chicago Ave"
    when "city" then "Chicago"
    when "state" then "IL"
    when "postal_code" then "60622"
    when /show_id|production_id/ then 4812
    when "starts_at" then "2026-12-12T20:00:00-06:00"
    when "email" then "pat@example.com"
    when "url" then "https://example.com/cocoscout"
    when "kind" then "fixed"
    when /amount_cents/ then 500
    when "code" then "SKETCH5"
    else field.type.start_with?("integer") ? 1 : "…"
    end
  end

  # The OpenAPI 3.1 description, from the same data.
  def openapi
    paths = {}
    endpoints.each do |endpoint|
      operation = {
        summary: endpoint.title, description: endpoint.description, operationId: endpoint.anchor.underscore,
        parameters: endpoint.path.scan(/\{(\w+)\}/).flatten.map { |name| { name: name, in: "path", required: true, schema: { type: name == "code" ? "string" : "integer" } } } +
                    endpoint.params.flat_map { |field| field.name.split(", ").map { |name| { name: name, in: "query", required: false, description: field.description, schema: { type: openapi_type(field.type) } } } },
        responses: { "200" => { description: "OK", content: { "application/json" => { schema: { type: "object" } } } },
                     "default" => { description: "An error: { error: { type, message } }", content: { "application/json" => { schema: { "$ref" => "#/components/schemas/Error" } } } } }
      }
      if endpoint.body.any?
        operation[:requestBody] = { required: true, content: { "application/json" => { schema: {
          type: "object",
          properties: endpoint.body.flat_map { |field| field.name.split(/, | or /).map { |name| [ name, { type: openapi_type(field.type), description: field.description } ] } }.to_h,
          required: endpoint.body.select(&:required).flat_map { |field| field.name.include?(" or ") ? [] : field.name.split(", ") }
        } } } }
      end
      (paths[endpoint.path] ||= {})[endpoint.method.downcase] = operation
    end
    {
      openapi: "3.1.0",
      info: { title: "CocoScout API", version: "1", description: "Shows, tickets, courses, and followers for Pro organizations. Docs: https://cocoscout.com/developers/reference" },
      servers: [ { url: BASE } ],
      security: [ { bearer: [] } ],
      components: { securitySchemes: { bearer: { type: "http", scheme: "bearer" } },
                    schemas: { Error: { type: "object", properties: { error: { type: "object", properties: { type: { type: "string" }, message: { type: "string" } } } } } } },
      paths: paths
    }
  end

  def openapi_type(type)
    case type.to_s
    when /\Ainteger/ then "integer"
    when /\Aboolean/ then "boolean"
    when /\Aarray/ then "array"
    when /\Aobject/ then "object"
    when /\Anumber/ then "number"
    else "string"
    end
  end

  # One plain-text file a tool can read the whole API from.
  def llms_txt
    out = [ "# CocoScout API", "", "> Shows, tickets, courses, and followers for Pro organizations, at #{BASE}.",
            "", "Send `Authorization: Bearer cs_live_…` with every request. Money is whole cents; times are ISO 8601 in the organization's time zone.",
            "Lists are { data, has_more, next }; pass next as `after`. Errors are { error: { type, message } }. Send an Idempotency-Key with writes.",
            "Buyers always pay on CocoScout's checkout page: to sell, POST /checkouts and send the buyer to checkout_url.",
            "MCP server: https://mcp.cocoscout.com. OpenAPI: https://cocoscout.com/developers/openapi.json", "" ]
    resources.each do |resource|
      out << "## #{resource.name}" << "" << resource.intro << ""
      resource.endpoints.each do |endpoint|
        out << "- #{endpoint.method} #{endpoint.path}: #{endpoint.title}. #{endpoint.description}"
        endpoint.params.each { |field| out << "  - query #{field.name} (#{field.type}): #{field.description}" }
        endpoint.body.each { |field| out << "  - body #{field.name} (#{field.type}#{', required' if field.required}): #{field.description}" }
      end
      out << ""
    end
    out << "## Webhooks" << "" << "Events: #{WebhookEndpoint::EVENTS.join(', ')}. Each POST carries CocoScout-Signature: t=<unix>,v1=<HMAC-SHA256 of \"<t>.<body>\" with your secret>."
    out.join("\n")
  end
end
