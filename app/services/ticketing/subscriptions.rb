# frozen_string_literal: true

module Ticketing
  # Season subscriptions (advanced ticketing §2a; the season redrawn, Tim,
  # 2026-12-09). A season is a grid of productions by series, priced by zone.
  #
  #   A series subscriber keeps the same seats on every date of one series,
  #   bought as one dated pass (one order per show, the money as any pass).
  #
  #   A "They choose" subscriber pays once at their zone's price and holds
  #   credits (a TicketPassHolding): one date for each production, picked
  #   with their seats from their own page. Each date they pick is an order
  #   on that show, paid by credit (TicketPassCredits.use!).
  #
  #   Renewal is by invitation: each series subscriber's seats are held on
  #   next season's dates until the close, and they may request other seats.
  class Subscriptions
    class Error < StandardError; end

    # ---- Zones ----

    # The ticket types on a date that own seats in a zone the season prices.
    def self.zone_tiers(pass, listing)
      listing.ticket_tiers.select { |tier| tier.live? && !tier.bundle? && !tier.lower_price? && !tier.pay_what_you_can? && pass.zone_price_cents(tier.name) }
    end

    def self.zone_tier(pass, listing, zone_name)
      zone_tiers(pass, listing).find { |tier| tier.name.casecmp?(zone_name.to_s.strip) }
    end

    # What one seat in a zone costs a series subscriber, fees and tax in.
    def self.all_in_cents(pass, rows, zone_name)
      tiers = rows.map { |row| zone_tier(pass, row.ticket_listing, zone_name) }
      return nil if tiers.any?(&:nil?)

      shares = TicketPricing.share(pass.zone_price_cents(zone_name), tiers.map(&:price_cents))
      items = rows.each_with_index.map do |row, index|
        { price_cents: shares[index], discount_cents: 0, tax_cents: TaxCalculator.for_ticket(row.ticket_listing, tiers[index], shares[index]).added_cents }
      end
      TicketPricing.quote(items: items, fee_mode: pass.fee_mode(rows)).total_cents
    end

    # ---- A series: the same seats on every date ----

    # seat id => its zone's name, for every seat a new subscriber may pick:
    # free on every date and, on a season priced by zone, in the same zone
    # on each.
    def self.open_seats(pass, rows = pass.rows)
      return {} if rows.empty? || rows.any? { |row| !row.ticket_listing.seated? }

      per_date = rows.map do |row|
        seating = Seating.new(row.ticket_listing)
        tiers = pass.zone_priced? ? zone_tiers(pass, row.ticket_listing) : [ row.ticket_tier ]
        tiers.each_with_object({}) do |tier, zones|
          seating.free_seats(tier).each { |seat| zones[seat.id] ||= (pass.zone_priced? ? tier.name : rows.first.ticket_tier.name) unless seat.accessible? }
        end
      end
      first = per_date.first
      first.select { |id, zone| per_date.all? { |zones| zones[id]&.casecmp?(zone) } }
    end

    # Seats a new subscriber may pick, best first.
    def self.free_seats(pass, rows = pass.rows)
      Seat.where(id: open_seats(pass, rows).keys).includes(:seat_section).sort_by(&:best_rank)
    end

    # Best available across the season: a block together where one exists.
    # On a season priced by zone, in the zone named, else the lowest priced.
    def self.best_seats(pass, quantity, rows = pass.rows, zone: nil)
      open = open_seats(pass, rows)
      if pass.zone_priced?
        zone ||= pass.priced_zones.sort_by(&:last).map(&:first).find { |name| open.count { |_, own| own.casecmp?(name) } >= quantity }
        open = open.select { |_, own| zone && own.casecmp?(zone) }
      end
      free = Seat.where(id: open.keys).includes(:seat_section).sort_by(&:best_rank)
      raise Inventory::SoldOut if free.size < quantity

      by_row = free.group_by { |s| [ s.seat_section_id, s.row_label ] }.values
      block = by_row.map { |seats| seats.sort_by(&:number).each_cons(quantity).find { |run| run.each_cons(2).all? { |a, b| b.number - a.number == 1 } } }.compact
                    .min_by { |run| run.sum(&:best_rank) }
      (block || free.first(quantity)).map(&:id)
    end

    # The map for a series: every seat on the chart, free when free on every
    # date. A season priced by zone shows each zone at its season price.
    # own: seat ids drawn as the viewer's own (a renewal's held seats).
    def self.payload(pass, rows = pass.rows, own: [])
      first = rows.first.ticket_listing
      tiers = pass.zone_priced? ? zone_tiers(pass, first) : rows.select { |row| row.ticket_listing_id == first.id }.map(&:ticket_tier)
      base = Seating.new(first).payload(tiers: tiers)
      open = open_seats(pass, rows)
      own = own.map(&:to_i).to_set
      base[:sections].each do |section|
        section[:seats].each do |seat|
          if own.include?(seat[:id]) then seat[:status] = "mine"
          elsif seat[:status] == "free" && !open.key?(seat[:id]) then seat[:status] = "sold"
          elsif seat[:status].in?(%w[held closed]) then seat[:status] = "sold"
          end
        end
      end
      prices = tiers.to_h { |tier| [ tier.id, pass.zone_priced? ? all_in_cents(pass, rows, tier.name) : pass.all_in_price_cents(rows) ] }
      base[:tiers].each { |tier| tier.merge!(price_cents: prices[tier[:id]]).except!(:per, :table_totals) }
      base[:sections].each { |section| section[:price_cents] = prices[section[:tier_id]] if section[:tier_id] }
      base
    end

    # What each picked seat becomes on each date: per row (in the order of
    # rows), [ seat id, ticket type, price, discount ]. A season priced by
    # zone shares the zone's price across the dates by each date's regular
    # price for that zone.
    def self.plan(pass, rows, seat_ids)
      unless pass.zone_priced?
        shares = pass.shares(rows)
        return rows.each_with_index.map do |row, index|
          price = [ row.ticket_tier.price_cents, shares[index] ].max
          seat_ids.map { |id| [ id, row.ticket_tier, price, price - shares[index] ] }
        end
      end

      seats = Seat.where(id: seat_ids).index_by(&:id)
      tiers = rows.map { |row| zone_tiers(pass, row.ticket_listing) }
      seat_ids.each_with_object(rows.map { [] }) do |id, per_row|
        own = tiers.map { |list| list.find { |tier| tier.sells_seat?(seats[id]) } }
        raise Error, "One of those seats isn't sold to subscribers. Pick again." if own.any?(&:nil?)

        shares = TicketPricing.share(pass.zone_price_cents(own.first.name), own.map(&:price_cents))
        own.each_with_index do |tier, index|
          price = [ tier.price_cents, shares[index] ].max
          per_row[index] << [ id, tier, price, price - shares[index] ]
        end
      end
    end

    # A subscriber's seats on the way in: picked, held for their renewal,
    # or best available. Called under no lock; reserve_all! checks again.
    def self.seats_for!(pass, quantity, rows, seat_ids: nil, renewing: nil)
      if renewing
        ids = renewing.seat_ids.map(&:to_i)
        raise Error, "Your renewal seats don't match this season's dates." unless ids.size == quantity
        # The checkout borrows them from the renewal hold (lend_renewal_seats!).
        return ids
      end
      ids = Array(seat_ids).map(&:to_i).reject(&:zero?).uniq
      return best_seats(pass, quantity, rows) if ids.empty?

      free = open_seats(pass, rows)
      raise Error, "Pick #{quantity} #{'seat'.pluralize(quantity)}." unless ids.size == quantity
      raise Error, "One of those seats isn't free on every date. Pick again." unless ids.all? { |id| free.key?(id) }

      ids
    end

    # The renewal checkout borrows the seats held for this subscriber for as
    # long as its hold lasts. Called inside the checkout's transaction: a
    # checkout that fails takes nothing, and one nobody pays for gives the
    # seats back to the renewal hold.
    def self.lend_renewal_seats!(renewing, seat_ids, until_time)
      TicketSeatHoldSeat.lend!(TicketSeatHoldSeat.where(ticket_seat_hold_id: renewing.seat_holds.select(:id), seat_id: seat_ids), until_time)
    end

    def self.settle!(subscription, paid_at:)
      subscription.with_lock do
        next unless subscription.status == "pending"

        order = subscription.ticket_purchase&.ticket_orders&.first
        holding = subscription.ticket_pass_holding
        subscription.update!(status: "active",
                             buyer_name: order&.buyer_name.presence || holding&.holder_name.presence || subscription.buyer_name,
                             buyer_email: order&.buyer_email.presence || holding&.holder_email.presence || subscription.buyer_email)
        if (old = subscription.renewed_from) && old.status.in?(%w[active renewal_open])
          old.update!(status: "renewed")
          old.seat_holds.each(&:release!)
        end
        if subscription.buyer_email.present?
          subscription.update!(follower: Follower.for!(subscription.organization, subscription.buyer_email, name: subscription.buyer_name, consented: false))
          TicketSubscriptionMailer.welcome(subscription).deliver_later
        end
        paid_at
      end
    end

    # ---- They choose: a date and seats for each production ----

    # A checkout for a "They choose" subscription: `quantity` seats in one
    # zone at a date picked later for each production. Nothing is held yet.
    def self.start_choice!(pass:, zone:, quantity:, renewing: nil)
      open = renewing ? pass.status == "on_sale" || pass.renewals_open? : pass.status == "on_sale" && (pass.sales_start_at.nil? || pass.sales_start_at <= Time.current)
      raise Error, "This season isn't on sale right now." unless open && pass.sells_choice? && (pass.sales_end_at.nil? || Time.current < pass.sales_end_at)
      quantity = quantity.to_i
      raise Error, "Choose how many seats." unless quantity.positive?
      raise Error, "You can purchase up to #{TicketPassCredits::MAX_PER_ORDER} seats at a time." if quantity > TicketPassCredits::MAX_PER_ORDER

      price = pass.zone_price_cents(zone)
      raise Error, "Choose a zone." unless price

      zone = pass.zone_prices.keys.find { |name| name.casecmp?(zone.to_s.strip) }
      productions = pass.coverages.count
      ends_on = pass.ends_on || choice_listings(pass).filter_map { |listing| listing.starts_at&.to_date }.max || 1.year.from_now.to_date
      ActiveRecord::Base.transaction do
        purchase = TicketPurchase.create!(organization: pass.organization, channel: "online", expires_at: TicketPassCredits::BUY_HOLD.from_now)
        holding = TicketPassCredits.hold!(purchase, pass, credits: productions * quantity, credit_value_cents: price / productions,
                                                          ends_on: ends_on, price_cents: price * quantity)
        purchase.ticket_subscriptions.create!(organization: pass.organization, ticket_pass: pass, ticket_pass_holding: holding, zone_name: zone,
                                              quantity: quantity, renewed_from: renewing, buyer_name: renewing&.buyer_name, buyer_email: renewing&.buyer_email)
        purchase.price!
        purchase
      end
    end

    # The dates of the productions a season covers that are still to play.
    def self.choice_listings(pass)
      pass.organization.ticket_listings.joins(:show).includes(:production, :ticket_tiers, show: :location)
          .where(production_id: pass.coverages.select(:production_id), shows: { canceled: false })
          .where(shows: { date_and_time: Time.current.. }).where.not(status: %w[canceled closed]).order("shows.date_and_time").to_a
    end

    # A "They choose" subscriber's season, production by production: the
    # date they have (its order and seats), or the dates they can pick.
    def self.choices(subscription)
      pass = subscription.ticket_pass
      holding = subscription.ticket_pass_holding
      listings = choice_listings(pass).group_by(&:production_id)
      # In the order they were picked, so "B 1, B 2" never reads "B 2, B 1".
      taken = holding.tickets.where(status: Ticket::SOLD_STATUSES).order(:id).includes(:seat, :ticket_order, ticket_listing: :show).group_by { |ticket| ticket.ticket_listing.production_id }
      pass.season_productions.map do |production|
        tickets = taken[production.id]
        open = tickets ? [] : listings[production.id].to_a.select { |listing| listing.selling? && zone_tier(pass, listing, subscription.zone_name)&.available? }
        { production: production, tickets: tickets, order: tickets&.first&.ticket_order, listing: tickets&.first&.ticket_listing, dates: open }
      end
    end

    # The map of one date for a "They choose" subscriber: their zone's free
    # seats, everything else grey.
    def self.choice_payload(subscription, listing)
      tier = zone_tier(subscription.ticket_pass, listing, subscription.zone_name)
      seating = Seating.new(listing)
      return nil unless tier && seating.seated?

      base = seating.payload(tiers: [ tier ])
      base[:tiers].each { |one| one.merge!(price_cents: 0).except!(:per, :table_totals) }
      base[:sections].each do |section|
        section[:price_cents] = 0 if section[:tier_id]
        section[:seats].each { |seat| seat[:status] = "sold" if seat[:status].in?(%w[held closed]) || (seat[:status] == "free" && seat[:tier_id] != tier.id) }
      end
      base
    end

    # They pick a date for one production, and their seats on it.
    def self.choose!(subscription, listing:, seat_ids: nil)
      raise Error, "This subscription isn't live." unless subscription.status.in?(%w[active renewal_open renewed]) && subscription.chooses_dates?

      pass = subscription.ticket_pass
      tier = zone_tier(pass, listing, subscription.zone_name)
      raise Error, "That date has no #{subscription.zone_name} seats." unless tier

      seating = Seating.new(listing)
      ids = Array(seat_ids).map(&:to_i).reject(&:zero?).uniq
      if seating.seated? && ids.any?
        raise Error, "Pick #{subscription.quantity} #{'seat'.pluralize(subscription.quantity)}." unless ids.size == subscription.quantity

        free = seating.free_seats(tier).map(&:id)
        raise Error, "One of those seats was just taken. Pick again." unless (ids - free).empty?
      end
      TicketPassCredits.use!(subscription.ticket_pass_holding, listing: listing, people: subscription.quantity, tier: tier, seats: ids.presence)
    rescue TicketPassCredits::Error => e
      raise Error, e.message
    end

    # ---- Renewal ----

    # Next season renews from last season's: every active series subscriber
    # gets their seats held on the matching series' new dates (the same seats
    # on the same chart, else the same section, row and number) until the
    # close, and everyone gets an invitation to renew.
    def self.open_renewal!(pass, closes_at:)
      from = pass.renews_from
      raise Error, "Choose which season this one renews from." unless from
      raise Error, "A renewal needs a close date in the future." unless closes_at && closes_at > Time.current
      problems = pass.season_problems
      raise Error, "Finish this season before opening renewal. #{problems.first}" if problems.any?

      pass.update!(renewal_closes_at: closes_at)
      invited = 0
      from.subscriptions.where(status: "active").includes(:seat_holds, :series).find_each do |sub|
        invited += 1 if invite!(sub, pass, closes_at)
      end
      invited
    end

    def self.invite!(sub, pass, closes_at)
      if sub.chooses_dates?
        return false unless pass.sells_choice? && pass.zone_price_cents(sub.zone_name)

        sub.update!(status: "renewal_open", renewal_pass: pass, renewal_series: nil, renewal_reminders: 0)
      else
        series = renewal_series(sub, pass)
        rows = series&.rows.to_a
        ids = rows.size >= 2 ? matching_seats(sub, rows) : []
        return false if ids.empty?

        TicketSubscription.transaction do
          hold_seats!(sub, pass, rows, ids, closes_at)
          sub.update!(status: "renewal_open", renewal_pass: pass, renewal_series: series, seat_ids: ids, quantity: ids.size, renewal_reminders: 0)
        end
      end
      TicketSubscriptionMailer.renewal(sub).deliver_later if sub.buyer_email.present?
      true
    end

    # Why one of last season's subscribers has no invitation, in a sentence
    # that is true of that subscriber.
    def self.not_invited_reason(sub, pass)
      if sub.chooses_dates?
        return "#{pass.name} does not sell a subscription whose subscribers choose their dates." unless pass.sells_choice?
        return "#{pass.name} has no price for #{sub.zone_name}." unless pass.zone_price_cents(sub.zone_name)
      else
        series = renewal_series(sub, pass)
        return "#{pass.name} has no series with its dates chosen." if series.nil? || series.rows.size < 2
        return "#{sub.seat_labels.to_sentence} #{sub.quantity == 1 ? 'is' : 'are'} not on the chart #{series.name} uses." if matching_seats(sub, series.rows).empty?
      end
      "Subscribed after renewal opened."
    end

    def self.late?(sub, pass) = not_invited_reason(sub, pass) == "Subscribed after renewal opened."

    # The new season's series a subscriber renews into: the one with their
    # series' name, else the one in the same place, else the only one.
    def self.renewal_series(sub, pass)
      all = pass.series.to_a
      old = sub.series
      (old && all.find { |series| series.name.casecmp?(old.name) }) ||
        (old && all[sub.ticket_pass.series.to_a.index(old).to_i]) || all.first
    end

    def self.hold_seats!(sub, pass, rows, ids, closes_at)
      rows.each do |row|
        hold = row.ticket_listing.seat_holds.create!(organization: pass.organization, name: "#{sub.buyer_name.presence || 'Subscriber'} (renewal)",
                                                     kind: "subscription", release_at: closes_at, ticket_subscription: sub)
        seating = Seating.new(row.ticket_listing)
        ids.each { |id| hold.hold_seats.create!(ticket_listing: row.ticket_listing, seat_id: id) unless seating.taken?(id) }
      end
    end

    # The subscriber's seats on the new chart: the same ids when the chart
    # is the same, else by section name, row and number.
    def self.matching_seats(sub, rows)
      chart = rows.first.ticket_listing.effective_seat_chart
      return [] unless chart

      sub.seats.filter_map do |seat|
        next seat.id if seat.seat_section.seat_chart_id == chart.id

        section = chart.sections.find { |s| s.name == seat.seat_section.name }
        section&.seats&.find_by(row_label: seat.row_label, number: seat.number)&.id
      end
    end

    # Everyone a season's renewal reaches: last season's subscribers who
    # were invited, whatever they did since.
    def self.invited(pass)
      return TicketSubscription.none unless pass.renews_from

      pass.renews_from.subscriptions.where(renewal_pass_id: pass.id).or(pass.renews_from.subscriptions.where(status: "active"))
    end

    # The close moves, and every held seat with it.
    def self.change_close!(pass, closes_at)
      raise Error, "The close needs a date in the future." unless closes_at && closes_at > Time.current

      pass.update!(renewal_closes_at: closes_at)
      TicketSeatHold.live.where(kind: "subscription", ticket_subscription_id: invited(pass).where(status: "renewal_open").select(:id)).update_all(release_at: closes_at, updated_at: Time.current)
    end

    # The seats free on every date of a new season's series for one
    # subscriber's renewal: open seats, plus the ones held for them.
    def self.renewal_payload(sub, series)
      rows = series.rows
      mine = TicketSeatHoldSeat.where(ticket_seat_hold_id: sub.seat_holds.select(:id)).pluck(:seat_id).to_set
      payload = payload(sub.renewal_pass, rows)
      payload[:sections].each do |section|
        section[:seats].each { |seat| seat[:status] = "free" if seat[:status] == "sold" && mine.include?(seat[:id]) && free_but_for?(sub, rows, seat[:id]) }
      end
      payload
    end

    def self.free_but_for?(sub, rows, seat_id)
      own = sub.seat_holds.map(&:id)
      rows.all? do |row|
        seating = Seating.new(row.ticket_listing)
        hold = seating.holds_by_seat[seat_id]
        !seating.tickets_by_seat.key?(seat_id) && (hold.nil? || own.include?(hold.ticket_seat_hold_id))
      end
    end

    # The box office answers a request: other seats, more or fewer of them,
    # or another series. The old holds are let go and the new seats held
    # until the close; the subscriber's link renews the new ones.
    def self.move_renewal!(sub, series:, seat_ids:, by: nil)
      raise Error, "This renewal isn't open." unless sub.status == "renewal_open" && sub.renewal_pass && !sub.chooses_dates?

      pass = sub.renewal_pass
      rows = series.rows
      ids = Array(seat_ids).map(&:to_i).reject(&:zero?).uniq
      raise Error, "Pick the seats to hold." if ids.empty?
      raise Error, "That series has no dates yet." if rows.size < 2

      TicketSubscription.transaction do
        sub.seat_holds.each(&:release!)
        open = open_seats(pass, rows)
        raise Error, "One of those seats isn't free on every date. Pick again." unless ids.all? { |id| open.key?(id) }

        hold_seats!(sub, pass, rows, ids, pass.renewal_closes_at)
        sub.update!(renewal_series: series, seat_ids: ids, quantity: ids.size, seat_request_answered_at: (Time.current if sub.seat_requested_at))
      end
      TicketSubscriptionMailer.seats_changed(sub).deliver_later if sub.buyer_email.present?
      sub
    end

    # A subscriber who is not coming back: their seats go on sale now.
    def self.not_renewing!(sub)
      raise Error, "This renewal isn't open." unless sub.status == "renewal_open"

      sub.seat_holds.each(&:release!)
      sub.update!(status: "released", seat_request_answered_at: (Time.current if sub.seat_requested_at && sub.seat_request_answered_at.nil?) || sub.seat_request_answered_at)
    end

    # A subscriber requests other seats: a short note to the box office.
    # Their held seats stay held while it is answered.
    def self.request_seats!(sub, note)
      note = note.to_s.squish.first(500)
      raise Error, "Write what you would like." if note.blank?
      raise Error, "This renewal isn't open." unless sub.renewable?

      sub.update!(seat_request: note, seat_requested_at: Time.current, seat_request_answered_at: nil)
    end

    # Who a reminder from the board reaches: invited, not yet renewed, with
    # an email address.
    def self.to_remind(pass)
      invited(pass).where(status: "renewal_open").where.not(buyer_email: [ nil, "" ]).order(:buyer_name).to_a
    end

    def self.remind!(pass)
      to_remind(pass).each { |sub| TicketSubscriptionMailer.renewal(sub).deliver_later }.size
    end

    # Daily: reminders 14 and 3 days before the close; after it, holds let go
    # (their release_at did) and the subscription is released.
    def self.sweep!(at = Time.current)
      TicketSubscription.where(status: "renewal_open").includes(:renewal_pass).find_each do |sub|
        closes = sub.renewal_pass&.renewal_closes_at
        next unless closes

        if closes <= at
          sub.update!(status: "released")
          next
        end
        due = closes - at <= 3.days ? 2 : (closes - at <= 14.days ? 1 : 0)
        next if due.zero? || sub.renewal_reminders >= due || sub.buyer_email.blank?

        sub.update!(renewal_reminders: due)
        TicketSubscriptionMailer.renewal(sub).deliver_later
      end
    end
  end
end
