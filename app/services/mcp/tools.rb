# frozen_string_literal: true

module Mcp
  # The tools CocoScout's MCP server offers (plan: ~/.claude/plans/cocoscout-api.md).
  # Each one is a call to the API's own endpoints, made inside the app with
  # the tool's key (PublicApi::V1::BaseController takes it from the Rack
  # env), so the same rules, scoping, test mode, and request log apply. A
  # read-only connection sees only the tools that look things up.
  #
  # Refunds, moving tickets, and moving or canceling dates are left out on
  # purpose (the API moves or cancels only a date with no cast, staff, or
  # contract, for keys): they happen in CocoScout, where the refund policy
  # and the buyers' emails are in front of whoever does them.
  module Tools
    class UnknownTool < StandardError; end

    TICKETS = { type: "array", description: "Ticket types and how many of each.",
                items: { type: "object", required: %w[ticket_type_id quantity],
                         properties: { ticket_type_id: { type: "integer" }, quantity: { type: "integer", minimum: 1 },
                                       amount_cents: { type: "integer", minimum: 0,
                                                       description: "Pay what you can only: what the buyer pays for each ticket. Leave it out and the buyer chooses on the checkout page." } } } }.freeze

    READ = [
      { name: "whats_on_sale", title: "What's on sale",
        description: "Upcoming dates with their ticket types, all-in prices, and seats left. A Pay what you can ticket says so, with its minimum and the amounts offered. Use the show ids with the other tools.",
        inputSchema: { type: "object", properties: { from: { type: "string", description: "First day, e.g. 2026-12-01 (default today)" },
                                                     to: { type: "string", description: "Last day" },
                                                     production_id: { type: "integer" } } } },
      { name: "how_is_it_selling", title: "How it's selling",
        description: "Sold, comps, sold elsewhere, checked in, and money for one show (show_id), or for every show of a production or in a date range. A Pay what you can ticket gives the average paid.",
        inputSchema: { type: "object", properties: { show_id: { type: "integer" }, production_id: { type: "integer" },
                                                     from: { type: "string" }, to: { type: "string" } } } },
      { name: "guest_list", title: "Guest list",
        description: "Everyone holding a ticket for a show, with their ticket type and whether they've checked in.",
        inputSchema: { type: "object", required: %w[show_id], properties: { show_id: { type: "integer" } } } },
      { name: "find_order", title: "Find an order",
        description: "Orders by the code read out at the door (like K7Q2), the buyer's email, or part of the buyer's name.",
        inputSchema: { type: "object", required: %w[query], properties: { query: { type: "string" } } } },
      { name: "find_patron", title: "Find a patron",
        description: "A person who purchased or gave, by email or part of their name or phone: when they last came, how many dates they attended, what they spent and gave, and whether they're a member or hold season seats.",
        inputSchema: { type: "object", required: %w[query], properties: { query: { type: "string" } } } },
      { name: "courses", title: "Courses",
        description: "Courses with their sessions, price (or Pay what you can, with its minimum), and seats left. With course_id, that course's students.",
        inputSchema: { type: "object", properties: { course_id: { type: "integer" }, status: { type: "string" } } } },
      { name: "followers", title: "Followers",
        description: "The mailing lists and their followers: who follows, where they came from, and who unsubscribed. since limits to recent changes.",
        inputSchema: { type: "object", properties: { email: { type: "string" }, mailing_list_id: { type: "integer" },
                                                     since: { type: "string", description: "e.g. 2026-11-18" } } } },
      { name: "productions_and_places", title: "Productions and places",
        description: "The organization's productions and its locations with their rooms, for adding dates.",
        inputSchema: { type: "object", properties: {} } }
    ].freeze

    WRITE = [
      { name: "checkout_link", title: "Send a checkout link",
        description: "Hold seats for 10 minutes and get a link where the buyer pays on CocoScout. Give the link to the buyer; card numbers never pass through this tool.",
        inputSchema: { type: "object", required: %w[show_id tickets],
                       properties: { show_id: { type: "integer" }, tickets: TICKETS, discount_code: { type: "string" },
                                     buyer_name: { type: "string" }, buyer_email: { type: "string" } } } },
      { name: "issue_comps", title: "Issue comps",
        description: "Free tickets for named guests, emailed with QR codes, counted against the date's comps.",
        inputSchema: { type: "object", required: %w[show_id guests],
                       properties: { show_id: { type: "integer" }, email_tickets: { type: "boolean" },
                                     guests: { type: "array", items: { type: "object", required: %w[name ticket_type_id],
                                                                        properties: { name: { type: "string" }, email: { type: "string" },
                                                                                      ticket_type_id: { type: "integer" }, quantity: { type: "integer" } } } } } } },
      { name: "discount_code", title: "Make a discount code",
        description: "A code buyers enter at checkout: amount_cents off (kind fixed) or percent off (kind percent), for a production, one show, or everything.",
        inputSchema: { type: "object", required: %w[code kind],
                       properties: { code: { type: "string" }, kind: { type: "string", enum: %w[fixed percent] }, amount_cents: { type: "integer" },
                                     percent: { type: "number" }, production_id: { type: "integer" }, show_id: { type: "integer" },
                                     max_uses: { type: "integer" } } } },
      { name: "add_follower", title: "Add a follower",
        description: "Add someone to the main mailing list, or to the lists named. Someone who unsubscribed is never added back.",
        inputSchema: { type: "object", required: %w[email], properties: { email: { type: "string" }, name: { type: "string" },
                                                                          mailing_list_ids: { type: "array", items: { type: "integer" } } } } },
      { name: "check_in", title: "Check someone in",
        description: "Admit a ticket at the door by its code. Says if it was already used or is for another show.",
        inputSchema: { type: "object", required: %w[ticket_code], properties: { ticket_code: { type: "string" } } } },
      { name: "create_show", title: "Add a date",
        description: "Add a date to a production. The place, room, and length are the production's latest date's unless given. If the production's ticketing includes it, it goes on sale with the production's ticket types.",
        inputSchema: { type: "object", required: %w[production_id starts_at],
                       properties: { production_id: { type: "integer" }, starts_at: { type: "string", description: "e.g. 2026-12-12T20:00:00-06:00" },
                                     duration_minutes: { type: "integer" }, location_id: { type: "integer" }, room_id: { type: "integer" },
                                     name: { type: "string" } } } },
      { name: "set_up_ticketing", title: "Set up ticketing",
        description: "Start a production selling tickets on CocoScout: its ticket types (a name, a price in cents, and how many seats), and who pays the fees (buyer or organization). Every upcoming date of the production goes on sale, and the box office opens if it wasn't yet. Ticket types are matched by name: a new name is added, a known one is changed. For Pay what you can (when the box office allows it), send one ticket type with pricing pay_what_you_can and minimum_cents (0 for no minimum); each buyer chooses what they pay.",
        inputSchema: { type: "object", required: %w[production_id],
                       properties: { production_id: { type: "integer" },
                                     ticket_types: { type: "array", description: "Required the first time.",
                                                     items: { type: "object",
                                                              properties: { name: { type: "string" }, price_cents: { type: "integer", minimum: 0 },
                                                                            pricing: { type: "string", enum: %w[fixed pay_what_you_can] },
                                                                            minimum_cents: { type: "integer", minimum: 0, description: "Pay what you can only: 0, or 100 ($1.00) or more." },
                                                                            quantity: { type: "integer", minimum: 0 } } } },
                                     fees: { type: "string", enum: %w[buyer organization] },
                                     opens_days_before: { type: "integer", description: "Sales open this many days before each date; 0 opens them as soon as a date is added." },
                                     max_per_order: { type: "integer", minimum: 1 } } } }
    ].freeze

    module_function

    def definitions(key)
      tools = READ.map { |t| t.merge(annotations: { title: t[:title], readOnlyHint: true }) }
      tools += WRITE.map { |t| t.merge(annotations: { title: t[:title], readOnlyHint: false, destructiveHint: false }) } if key.write?
      tools
    end

    def call(key, name, args, host:)
      tool = (READ + (key.write? ? WRITE : [])).find { |t| t[:name] == name }
      raise UnknownTool, "There's no #{name} tool#{' for a read-only connection' if WRITE.any? { |t| t[:name] == name }}." unless tool

      api = Api.new(key, host)
      data = public_send("run_#{name}", api, args.to_h.transform_keys(&:to_s))
      { content: [ { type: "text", text: JSON.generate(data) } ], structuredContent: data, isError: false }
    rescue Api::Failed => e
      { content: [ { type: "text", text: e.message } ], isError: true }
    end

    # ---- Reads ---------------------------------------------------------

    def run_whats_on_sale(api, args)
      shows = api.get("/v1/shows", status: "on_sale", from: args["from"], to: args["to"], production_id: args["production_id"], limit: 100)["data"]
      { shows: shows.map { |s| s.slice("id", "production", "name", "starts_at", "status", "seats_left", "venue", "url").merge("ticket_types" => s["ticket_types"].map { |t| type_on_sale(t) }) } }
    end

    # A ticket type as What's on sale gives it; Pay what you can says so, from its minimum.
    def type_on_sale(type)
      row = type.slice("id", "name", "all_in_cents", "seats_left")
      return row unless type["pricing"] == "pay_what_you_can"

      minimum = type.dig("pay_what_you_can", "minimum_cents").to_i
      row.merge("price" => minimum.positive? ? "#{TicketTier::PWYC_NAME}, from #{ActiveSupport::NumberHelper.number_to_currency(minimum / 100.0)}" : TicketTier::PWYC_NAME,
                "pay_what_you_can" => type["pay_what_you_can"])
    end

    def run_how_is_it_selling(api, args)
      return api.get("/v1/shows/#{args['show_id'].to_i}/sales") if args["show_id"].present?

      shows = api.get("/v1/shows", from: args["from"].presence || "all", to: args["to"], production_id: args["production_id"], limit: 25)["data"]
      sales = shows.map { |s| api.get("/v1/shows/#{s['id']}/sales").merge("starts_at" => s["starts_at"], "production" => s.dig("production", "name")) }
      totals = %w[sold paid comps sold_elsewhere checked_in gross_cents].to_h { |k| [ k, sales.sum { |row| row[k].to_i } ] }
      { totals: totals, shows: sales }
    end

    def run_guest_list(api, args)
      tickets = api.all("/v1/tickets", show_id: args["show_id"].to_i)
      { show_id: args["show_id"].to_i, count: tickets.size, checked_in: tickets.count { |t| t["checked_in_at"] },
        guests: tickets.map { |t| t.slice("holder_name", "ticket_type", "status", "checked_in_at", "order_code", "code") } }
    end

    def run_find_order(api, args)
      query = args["query"].to_s.strip
      orders = if query.include?("@") then api.get("/v1/orders", email: query)["data"]
      elsif query.match?(/\A[A-Za-z0-9]{3,8}\z/) && (one = api.get("/v1/orders/#{query}", allow_missing: true)) then [ one ]
      else api.get("/v1/orders", q: query)["data"]
      end
      { orders: orders.first(20) }
    end

    def run_find_patron(api, args)
      query = args["query"].to_s.strip
      { patrons: api.get("/v1/patrons", (query.include?("@") ? { email: query } : { q: query }).merge(limit: 20))["data"] }
    end

    def run_courses(api, args)
      return { students: api.all("/v1/courses/#{args['course_id'].to_i}/registrations") } if args["course_id"].present?

      { courses: api.get("/v1/courses", status: args["status"], limit: 100)["data"] }
    end

    def run_followers(api, args)
      { mailing_lists: api.get("/v1/mailing_lists")["data"],
        followers: api.get("/v1/followers", email: args["email"], mailing_list_id: args["mailing_list_id"], updated_since: args["since"], limit: 100)["data"] }
    end

    def run_productions_and_places(api, _args)
      { productions: api.get("/v1/productions", limit: 100)["data"].map { |p| p.slice("id", "name", "first_show_at", "last_show_at") },
        locations: api.get("/v1/locations", limit: 100)["data"].map { |l| l.slice("id", "name", "rooms") } }
    end

    # ---- Writes --------------------------------------------------------

    def run_checkout_link(api, args)
      body = { show_id: args["show_id"], tickets: args["tickets"], discount_code: args["discount_code"],
               buyer: { name: args["buyer_name"], email: args["buyer_email"] } }
      order = api.post("/v1/checkouts", body)
      order.slice("checkout_url", "expires_at", "total_cents", "code", "amount_to_choose")
    end

    def run_issue_comps(api, args)
      api.post("/v1/comps", { show_id: args["show_id"], guests: args["guests"], email_tickets: args.fetch("email_tickets", true) })
    end

    def run_discount_code(api, args)
      api.post("/v1/discount_codes", args.slice("code", "kind", "amount_cents", "percent", "production_id", "show_id", "max_uses"))
    end

    def run_add_follower(api, args)
      api.post("/v1/followers", args.slice("email", "name", "mailing_list_ids"))
    end

    def run_check_in(api, args)
      api.post("/v1/tickets/#{ERB::Util.url_encode(args['ticket_code'].to_s)}/check_in", {}, allow_unprocessable: true)
    end

    def run_create_show(api, args)
      api.post("/v1/shows", args.slice("production_id", "starts_at", "duration_minutes", "location_id", "room_id", "name"))
    end

    def run_set_up_ticketing(api, args)
      api.put("/v1/productions/#{args['production_id'].to_i}/ticketing", args.slice("ticket_types", "fees", "opens_days_before", "max_per_order"))
    end

    # Calls into the API inside the app, as the tool's key.
    class Api
      class Failed < StandardError; end

      def initialize(key, host)
        @key = key
        @host = host.to_s.sub(/\Amcp\./, "api.")
      end

      def get(path, allow_missing: false, **query)
        status, payload = request("GET", path, query: query)
        return nil if allow_missing && status == 404

        check!(status, payload)
      end

      def post(path, body, allow_unprocessable: false)
        status, payload = request("POST", path, body: body)
        return payload if allow_unprocessable && status == 422

        check!(status, payload)
      end

      def put(path, body)
        status, payload = request("PUT", path, body: body)
        check!(status, payload)
      end

      # Every page of a list, up to 1,000 rows.
      def all(path, **query)
        rows = []
        after = nil
        loop do
          page = get(path, **query, limit: 200, after: after)
          rows.concat(page["data"])
          break unless page["has_more"] && rows.size < 1_000

          after = page["next"]
        end
        rows
      end

      private

      def request(method, path, query: {}, body: nil)
        query_string = query.compact_blank.to_query
        env = Rack::MockRequest.env_for("https://#{@host}#{path}#{"?#{query_string}" if query_string.present?}",
                                        method: method, input: body ? JSON.generate(body) : "",
                                        "CONTENT_TYPE" => "application/json", "HTTP_ACCEPT" => "application/json",
                                        # Rack's mock env leaves Host out, and the app's host check
                                        # (config.hosts) turns a request without one away.
                                        "HTTP_HOST" => @host)
        env["cocoscout.api_key"] = @key
        status, _headers, rack_body = Rails.application.call(env)
        text = +""
        rack_body.each { |chunk| text << chunk }
        rack_body.close if rack_body.respond_to?(:close)
        [ status, text.present? ? JSON.parse(text) : {} ]
      end

      def check!(status, payload)
        return payload if status < 400

        raise Failed, payload.dig("error", "message") || "CocoScout couldn't do that (#{status})."
      end
    end
  end
end
