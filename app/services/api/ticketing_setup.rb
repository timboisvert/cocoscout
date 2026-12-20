# frozen_string_literal: true

module Api
  # Setting ticketing up through the API, so an organization can run its
  # ticketing from its own tools and never open the Ticketing pages
  # (Tim, 2026-12-09). It is the app's own set-up underneath: a production
  # starts selling the way the Tickets question does (TicketsAnswer), its
  # dates are listed by ProductionTicketingDates, and its ticket types reach
  # them through ProductionTicketingSync. The cascade holds: box office, then
  # production, then date.
  module TicketingSetup
    module_function

    # Who pays the fees, in the API's words and the columns'.
    FEES = { "buyer" => "buyer", "organization" => "org", "org" => "org" }.freeze
    FEE_WORDS = { "buyer" => "buyer", "org" => "organization" }.freeze
    TIER_FIELDS = %w[description hidden unlock_code min_per_order max_per_order sells_at].freeze
    NEW_DATE_STATUSES = %w[on_sale draft paused closed].freeze

    def error(type, message, status: :unprocessable_content) = PublicApi::V1::BaseController::Error.new(type, message, status: status)

    # "buyer" or "organization" → the column's word; nil when left out or null.
    def fee_mode(value)
      return nil if value.blank?

      FEES[value.to_s] || raise(error("bad_parameter", "fees is buyer or organization.", status: :bad_request))
    end

    # ticket_types: [{ name, price_cents, quantity, … }] → attributes.
    def tier_rows(rows)
      return [] if rows.nil?
      raise error("bad_parameter", "ticket_types is a list like [{ \"name\": \"General\", \"price_cents\": 2000, \"quantity\": 60 }].", status: :bad_request) unless rows.is_a?(Array)

      rows.map do |row|
        row = row.respond_to?(:to_unsafe_h) ? row.to_unsafe_h : row.to_h
        row = row.stringify_keys
        # Pay what you can: one ticket, minimum_cents in place of price_cents.
        if row["pricing"].to_s == "pay_what_you_can"
          minimum = row.key?("minimum_cents") ? row["minimum_cents"] : row["price_cents"]
          minimum = minimum.nil? ? 0 : minimum
          unless minimum.to_s.match?(/\A\d+\z/) && (minimum.to_i.zero? || minimum.to_i >= TicketTier::PWYC_LEAST_PAID_CENTS)
            raise error("invalid_minimum", "minimum_cents is 0 for no minimum, or 100 ($1.00) or more.", status: :bad_request)
          end

          attrs = { pricing: "pay_what_you_can", name: row["name"].to_s.squish.presence || TicketTier::PWYC_NAME, price_cents: minimum.to_i }
          attrs[:quantity] = row["quantity"].presence&.to_i if row.key?("quantity")
          attrs[:description] = row["description"] if row.key?("description")
          attrs[:sells_at] = row["sells_at"] if row.key?("sells_at")
          next attrs
        end
        name = row["name"].to_s.squish
        unless name.present? && row["price_cents"].to_s.match?(/\A\d+\z/)
          raise error("bad_parameter", "Each ticket type needs a name and a price_cents of 0 or more.", status: :bad_request)
        end

        attrs = { name: name, price_cents: row["price_cents"].to_i }
        attrs[:quantity] = row["quantity"].presence&.to_i if row.key?("quantity")
        TIER_FIELDS.each { |field| attrs[field.to_sym] = row[field] if row.key?(field) }
        attrs
      end
    end

    # A production starts (or stops) selling on CocoScout.
    #   selling        true unless it says false
    #   fees           buyer, organization, or null for the box office's
    #   ticket_types   added by name, or changed where the name is known
    #   opens_days_before, closes_minutes_before, max_per_order
    def production!(production, body)
      body = body.respond_to?(:to_unsafe_h) ? body.to_unsafe_h.stringify_keys : body.to_h.stringify_keys
      if body.key?("selling") && !Api::Params.bool(body["selling"], default: true)
        TicketsAnswer.apply!(production, mode: "none")
        return production.reload
      end

      rows = tier_rows(body["ticket_types"])
      pwyc = pay_what_you_can_row(rows)
      setup = ProductionTicketing.for(production)
      if rows.empty? && setup.ticket_tiers.none? { |t| t.live? }
        raise error("missing_parameter", "ticket_types is required: #{production.name} has no ticket types yet.", status: :bad_request)
      end

      ProductionTicketing.transaction do
        attrs = {}
        attrs[:fee_mode] = fee_mode(body["fees"]) if body.key?("fees")
        if body.key?("opens_days_before")
          days = body["opens_days_before"].to_i
          attrs[:schedule_mode] = days.positive? ? "relative" : "immediate"
          attrs[:opens_days_before] = days if days.positive?
        end
        attrs[:online_close_minutes] = body["closes_minutes_before"].to_i if body.key?("closes_minutes_before")
        attrs[:max_per_order] = body["max_per_order"].presence&.to_i if body.key?("max_per_order")
        was = setup.dup
        setup.update!(attrs) if attrs.any?
        if pwyc
          setup.save! if setup.new_record?
          PricingWay.switch!(setup, to: "pay_what_you_can") unless setup.ticket_tiers.active.pay_what_you_can.exists?
          setup.ticket_tiers.active.pay_what_you_can.first.update!(pwyc.except(:pricing))
        else
          # Only fixed-price types sent switch it back: an update with no
          # ticket_types (the fees, the dates) leaves the way as it is.
          PricingWay.switch!(setup, to: "fixed") if rows.any? && setup.persisted? && setup.ticket_tiers.active.pay_what_you_can.exists?
          upsert_tiers!(setup.ticket_tiers, rows)
        end
        TicketsAnswer.apply!(production, mode: "cocoscout")
        # Dates still on the old schedule move to the new one, as on the page.
        if %w[schedule_mode opens_days_before online_close_minutes].any? { |a| was.public_send(a) != setup.public_send(a) }
          ProductionTicketingDates.reschedule!(setup, was: was)
        end
      end
      production.reload
    rescue TicketsAnswer::Error, PricingWay::Error => e
      raise error("cannot_change", e.message)
    end

    # A Pay what you can row, which is a date's only ticket type.
    def pay_what_you_can_row(rows)
      pwyc = rows.find { |row| row[:pricing] == "pay_what_you_can" }
      if pwyc && rows.size > 1
        raise error("one_way", "A date is priced one way: send one Pay what you can ticket type, or fixed-price ones.", status: :bad_request)
      end

      pwyc
    end

    # Ticketing for a date just added (POST /v1/shows with ticketing):
    #   - a production that isn't selling yet is set up with these ticket
    #     types and fees, which lists every upcoming date of it, this one too;
    #   - a production that is selling lists the date with its own types;
    #     ticket types given that differ from them become the date's own.
    def new_date!(show, body)
      body = body.respond_to?(:to_unsafe_h) ? body.to_unsafe_h.stringify_keys : body.to_h.stringify_keys
      status = body["status"].presence || "on_sale"
      unless NEW_DATE_STATUSES.include?(status)
        raise error("bad_parameter", "ticketing.status is #{NEW_DATE_STATUSES.to_sentence(last_word_connector: ', or ', two_words_connector: ' or ')}.", status: :bad_request)
      end

      production = show.production
      rows = tier_rows(body["ticket_types"])
      mode = body.key?("fees") ? fee_mode(body["fees"]) : nil
      setup = production.production_ticketing
      if setup&.enabled?
        ProductionTicketingDates.sync!(setup)
      else
        production!(production, body.slice("fees", "ticket_types"))
        setup = production.reload.production_ticketing
      end
      listing = TicketListing.find_by(show_id: show.id)
      if listing.nil? && setup.event_matching == "manual"
        # A production that sells hand-picked dates: this one is picked.
        setup.production_ticketing_shows.find_or_create_by!(show: show)
        ProductionTicketingDates.sync!(setup)
        listing = TicketListing.find_by(show_id: show.id)
      end
      unless listing
        raise error("not_included", "#{production.name} doesn't sell tickets for a #{show.event_type.to_s.humanize(capitalize: false)}. Add it as a show, or choose which events it sells in Ticketing.")
      end

      if pay_what_you_can_row(rows) && !setup.ticket_tiers.active.pay_what_you_can.exists?
        raise error("one_way", "#{production.name} is priced at a fixed price. To price this date Pay what you can, give it its own prices (PUT /v1/shows/#{show.id}/ticketing with own_prices: true), then POST /v1/ticket_types with show_id and pricing: \"pay_what_you_can\".")
      end
      # A date that follows its production has the production's minimum:
      # another one given here is refused, never quietly dropped.
      if (pwyc = pay_what_you_can_row(rows)) && (theirs = setup.ticket_tiers.active.pay_what_you_can.first) && theirs.price_cents.to_i != pwyc[:price_cents].to_i
        raise error("one_way", "#{production.name} has a minimum of #{format('$%.2f', theirs.price_cents.to_i / 100.0)} on every date. To give this date another, give it its own prices (PUT /v1/shows/#{show.id}/ticketing with own_prices: true), then PATCH its Pay what you can ticket type.")
      end
      own_types!(listing, rows) if rows.any? && !pay_what_you_can_row(rows) && !same_types?(setup.ticket_tiers.select { |t| t.live? }, rows)
      listing.update!(fee_mode: mode) if mode && listing.effective_fee_mode != mode
      listing.update!(status: status) if listing.status != status && !(status == "on_sale" && listing.status == "on_sale")
      listing
    end

    # The date's own ticket types: exactly the ones given.
    def own_types!(listing, rows)
      if listing.inherits_tiers
        listing.update!(inherits_tiers: false)
        listing.ticket_tiers.update_all(source_tier_id: nil, updated_at: Time.current)
      end
      named = rows.map { |row| row[:name].downcase }
      listing.ticket_tiers.reload.select { |t| t.live? && named.exclude?(t.name.to_s.downcase) }.each(&:retire!)
      upsert_tiers!(listing.ticket_tiers, rows)
    end

    def upsert_tiers!(tiers, rows)
      existing = tiers.reload.select { |t| t.live? }.index_by { |t| t.name.to_s.downcase }
      position = tiers.maximum(:position).to_i
      rows.each do |row|
        if (tier = existing[row[:name].downcase])
          # Known by its name, whatever the capitals: the name stays as it is.
          tier.update!(row.except(:name))
        else
          tiers.create!(row.merge(position: position += 1))
        end
      end
    end

    def same_types?(tiers, rows)
      have = tiers.map { |t| [ t.name.to_s.downcase, t.price_cents, t.quantity ] }.sort_by(&:first)
      want = rows.map { |r| [ r[:name].downcase, r[:price_cents], r.key?(:quantity) ? r[:quantity] : tiers.find { |t| t.name.to_s.downcase == r[:name].downcase }&.quantity ] }.sort_by(&:first)
      have == want
    end
  end
end
