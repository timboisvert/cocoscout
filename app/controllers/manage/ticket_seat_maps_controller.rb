# frozen_string_literal: true

module Manage
  # A date's seat map (advanced ticketing plan §1, redrawn 2026-12-08): one
  # map, four numbers over it, one bar for the seats that are picked (hold
  # them, issue comps, sell them at the box office), the order behind any
  # sold seat (move the party, refund, open the order), and the holds on the
  # date, each with when it ends and one button.
  class TicketSeatMapsController < Manage::TicketingBaseController
    before_action :set_listing

    SOLD_WORDS = { "online" => "Sold online", "embed" => "Sold online", "api" => "Sold online", "door_cash" => "Sold at the box office", "door_card" => "Sold at the box office",
                   "door_tap" => "Sold at the box office", "comp" => "A comp, issued", "pass" => "Booked with a pass", "door_pass" => "Booked with a pass",
                   "group" => "A group's tickets, issued", "elsewhere" => "Sold elsewhere, recorded" }.freeze

    def show
      return redirect_to(manage_ticket_listing_path(@listing), alert: "This date sells by count, not by seat.") unless @listing.seated?

      seating = Ticketing::Seating.new(@listing)
      @payload = seating.payload
      respond_to do |format|
        format.html { desk(seating) }
        format.json { render json: @payload }
      end
    end

    def create_hold
      ids = Array(params[:seat_ids]).map(&:to_i).uniq
      return redirect_to(manage_ticket_listing_seats_path(@listing), alert: "Tap the seats to hold first.") if ids.empty?

      seating = Ticketing::Seating.new(@listing)
      taken = ids.select { |id| seating.taken?(id) || !seating.seats.key?(id) }
      return redirect_to(manage_ticket_listing_seats_path(@listing), alert: "#{helpers.pluralize(taken.size, 'seat')} of those #{taken.size == 1 ? 'is' : 'are'} already sold or held.") if taken.any?

      hold = @listing.seat_holds.new(organization: Current.organization, name: params[:name].to_s.squish.presence || TicketSeatHold::KIND_LABELS[params[:kind].to_s] || "Held",
                                     kind: params[:kind].to_s.presence_in(TicketSeatHold::KINDS) || "manual", created_by: Current.user,
                                     release_at: (Time.zone.parse(params[:release_at].to_s) rescue nil))
      hold.transaction do
        hold.save!
        ids.each { |id| hold.hold_seats.create!(ticket_listing: @listing, seat_id: id) }
      end
      redirect_to manage_ticket_listing_seats_path(@listing), notice: "#{helpers.pluralize(ids.size, 'seat')} held: #{hold.name}."
    rescue ActiveRecord::RecordInvalid => e
      redirect_to manage_ticket_listing_seats_path(@listing), alert: e.record.errors.full_messages.to_sentence
    end

    # A sold seat's party moves: its tickets, the tapped one first, go to the
    # free seats picked, in the order they were picked. One email names every
    # seat that changed.
    def move
      chart = @listing.effective_seat_chart
      ticket_ids = Array(params[:ticket_ids].presence || params[:ticket_id]).map(&:to_i)
      seat_ids = Array(params[:seat_ids].presence || params[:seat_id]).map(&:to_i)
      tickets = @listing.tickets.where(id: ticket_ids).index_by(&:id)
      seats = chart ? Seat.joins(:seat_section).where(seat_sections: { seat_chart_id: chart.id }, id: seat_ids).index_by(&:id) : {}
      pairs = ticket_ids.zip(seat_ids).filter_map { |ticket_id, seat_id| [ tickets[ticket_id], seats[seat_id] ] if tickets[ticket_id] && seats[seat_id] }
      return redirect_to(manage_ticket_listing_seats_path(@listing), alert: "Tap a sold seat, choose Move, and then tap the seats to move the party to.") if pairs.empty?

      moved = []
      ActiveRecord::Base.transaction do
        pairs.each do |ticket, seat|
          from = ticket.seat_label
          Ticketing::SeatMoves.move!(ticket, seat, by: Current.user, email: false)
          moved << [ from, ticket.seat_label ]
        end
      end
      order = pairs.first.first.ticket_order
      TicketOrderMailer.seats_changed(order, moved, by: Current.user).deliver_later if params[:email] != "0" && order.buyer_email.present?
      redirect_to manage_ticket_listing_seats_path(@listing), notice: "#{order.buyer_name.presence || 'The party'} moved to #{moved.map(&:last).to_sentence}."
    rescue Ticketing::SeatMoves::Error => e
      redirect_to manage_ticket_listing_seats_path(@listing), alert: e.message
    end

    # Free seats picked and sold on the spot (the bar's "Sell at the box
    # office"): cash is recorded now; a card is paid on the buyer's own
    # phone, from the code the next page shows, while the seats are held.
    def sell
      ids, by_tier = picked_by_tier
      return redirect_to(manage_ticket_listing_seats_path(@listing), alert: "Tap the seats to sell first.") if ids.empty?
      return redirect_to(manage_ticket_listing_seats_path(@listing), alert: "One of those seats isn't sold as any ticket type.") if by_tier.key?(nil)

      quantities = by_tier.to_h { |tier, seat_ids| [ tier.id.to_s, seat_ids.size.to_s ] }
      # Pay what you can: the amount for each ticket, chosen with the buyer.
      each = PricingOptions.cents_from(params[:pwyc_other]) || PricingOptions.cents_from(params[:pwyc_amount])
      pwyc_count = by_tier.sum { |tier, seat_ids| tier.pay_what_you_can? ? seat_ids.size : 0 }
      if params[:pay] == "card"
        buyer = TicketDoor.buyer!(@listing, params[:buyer_name], params[:buyer_email])
        order = TicketCheckout.start!(listing: @listing, quantities: quantities, channel: "door_card", at_door: true, client_ip: request.remote_ip, seats: ids,
                                      amount_cents: (each if pwyc_count.positive?))
        order.update!(**buyer, issued_by: Current.user)
        return redirect_to(door_card_path(@listing, token: order.token))
      end

      order = Ticketing::SeatPlan.with(ids) { TicketDoor.new(@listing, Current.user).sell(quantities, kind: "cash", buyer_name: params[:buyer_name], buyer_email: params[:buyer_email],
                                                                                  pwyc_total_cents: (each * pwyc_count if each && pwyc_count.positive?), pwyc_in_all: false) }
      redirect_to manage_ticket_listing_seats_path(@listing),
                  notice: "#{helpers.pluralize(ids.size, 'seat')} sold. Collect #{helpers.number_to_currency(order.total_cents / 100.0)} in cash."
    rescue TicketCheckout::Error => e
      redirect_to manage_ticket_listing_seats_path(@listing), alert: e.message
    end

    # The wheelchair spaces and companion seats on this date: let go to
    # everyone, or kept again for people who need them.
    def access
      keep = params[:keep] == "1"
      @listing.update!(access_seats_let_go_at: keep ? nil : Time.current)
      WaitlistOfferJob.perform_later(@listing.id) if !keep && @listing.waitlist_entries.live.exists?
      # A date sold by count has no map: its places are on the date's own page.
      redirect_to (@listing.seated? ? manage_ticket_listing_seats_path(@listing) : manage_ticket_listing_path(@listing)),
                  notice: keep ? "Wheelchair spaces and companion seats are kept for people who need them again." : "Wheelchair spaces and companion seats are on sale to everyone on this date."
    end

    # Free seats picked, a name and an email: comps in exactly those seats.
    def comp
      ids, by_tier = picked_by_tier
      return redirect_to(manage_ticket_listing_seats_path(@listing), alert: "Tap the seats to issue as comps first.") if ids.empty?
      return redirect_to(manage_ticket_listing_seats_path(@listing), alert: "One of those seats isn't sold as any ticket type.") if by_tier.key?(nil)

      guests = by_tier.map { |tier, seat_ids| TicketComps::Guest.new(name: params[:name].to_s, email: params[:email].to_s.strip.downcase, tier: tier, quantity: seat_ids.size) }
      Ticketing::SeatPlan.with(ids) { TicketComps.give!(@listing, guests, by: Current.user, note: params[:note], email_them: params[:email].present?) }
      redirect_to manage_ticket_listing_seats_path(@listing), notice: "#{helpers.pluralize(ids.size, 'comp')} issued to #{params[:name].to_s.squish}."
    rescue TicketComps::Error, TicketCheckout::Error => e
      redirect_to manage_ticket_listing_seats_path(@listing), alert: e.message
    end

    def release_hold
      hold = @listing.seat_holds.find(params[:hold_id])
      hold.release!
      WaitlistOfferJob.perform_later(@listing.id) if @listing.waitlist_entries.live.exists?
      redirect_to manage_ticket_listing_seats_path(@listing), notice: "#{hold.name} let go: #{helpers.pluralize(hold.hold_seats.size, 'seat')} back on sale."
    end

    private

    # The picked seats that are on this date's chart, and the same ids by the
    # ticket type that owns each (nil for a seat nobody sells).
    def picked_by_tier = Ticketing::Seating.picked_by_tier(@listing, params[:seat_ids])

    # Everything the page draws beside the picture: the four numbers, the
    # order behind each sold seat, and the holds.
    def desk(seating)
      seats = @payload[:sections].flat_map { |section| section[:seats] }.reject { |seat| seat[:status] == "killed" }
      free = seats.select { |seat| seat[:status] == "free" }
      plain_left = free.reject { |seat| seat[:kind].in?(Seat::ACCESSIBLE_KINDS) }.group_by { |seat| seat[:tier_id] }.transform_values(&:size)
      # Kept for access: a free wheelchair space or companion seat whose
      # price still has other seats free (the rule buyers meet).
      kept = @listing.access_seats_kept? ? free.select { |seat| seat[:kind].in?(Seat::ACCESSIBLE_KINDS) && plain_left[seat[:tier_id]].to_i.positive? } : []
      kept_ids = kept.to_set { |seat| seat[:id] }
      @payload[:sections].each { |section| section[:seats].each { |seat| seat[:kept] = true if kept_ids.include?(seat[:id]) } }
      zones = @payload[:tiers].reject { |tier| tier[:lower_price] }.select { |tier| seats.any? { |seat| seat[:tier_id] == tier[:id] } }
      open_zones = zones.count { |tier| free.any? { |seat| seat[:tier_id] == tier[:id] && !kept_ids.include?(seat[:id]) } }

      @holds = @listing.seat_holds.live.includes(:hold_seats, :owner).order(:created_at).to_a
      @seat_count = seats.size
      @sold = seats.count { |seat| seat[:status] == "sold" }
      @held = seats.count { |seat| seat[:status] == "held" }
      @kept = kept.size
      @kept_words = [ [ "wheelchair", "wheelchair space" ], [ "companion", "companion seat" ] ].filter_map { |kind, word|
        count = kept.count { |seat| seat[:kind] == kind }
        helpers.pluralize(count, word) if count.positive?
      }.to_sentence
      @access_seats = seats.count { |seat| seat[:kind].in?(Seat::ACCESSIBLE_KINDS) }
      @for_sale = free.size - kept.size
      @for_sale_words = if @for_sale.zero? then "Nothing is left to sell"
      elsif zones.size < 2 then "open to buyers now"
      elsif open_zones == zones.size then "in every zone"
      else "in #{open_zones} of #{zones.size} zones"
      end
      @held_words = @holds.group_by(&:kind).map { |kind, holds|
        count = holds.sum { |hold| hold.hold_seats.size }
        case kind
        when "house" then helpers.pluralize(count, "house seat")
        when "group" then holds.one? ? "one group" : "#{holds.size} groups"
        when "subscription" then "#{count} for subscribers"
        when "members" then "#{count} for members"
        when "outside_sale" then "#{count} sold on another site"
        when "accessible" then "#{count} for access"
        else "#{count} held by hand"
        end
      }.to_sentence
      @payload[:orders] = orders_behind(seats)
      # A room with tables that go to one party leads with them.
      @tables = seating.tables.rows
      @payload[:subscriber_hold_ids] = @holds.select { |hold| hold.kind == "subscription" || hold.ticket_subscription_id }.map(&:id)
    end

    # order id => what the panel beside the map says about it.
    def orders_behind(seats)
      ids = seats.filter_map { |seat| seat[:order_id] if seat[:status] == "sold" }.uniq
      orders = Current.organization.ticket_orders.where(id: ids).includes(tickets: [ :ticket_tier, { seat: { seat_section: :seat_chart } } ]).to_a
      subscribers = TicketSubscription.where(organization: Current.organization, ticket_purchase_id: orders.filter_map(&:ticket_purchase_id)).pluck(:ticket_purchase_id).to_set
      orders.to_h do |order|
        tickets = order.tickets.select { |ticket| ticket.ticket_listing_id == @listing.id && ticket.seat_id && ticket.status.in?(Ticket::SOLD_STATUSES) }
        tickets = tickets.sort_by { |ticket| [ ticket.seat.seat_section_id, ticket.seat.row_label.to_s, ticket.seat.number.to_i ] }
        day = (order.paid_at || order.created_at).in_time_zone
        [ order.id, {
          name: order.buyer_name.presence || order.buyer_email.presence || "No name given",
          sold: "#{SOLD_WORDS.fetch(order.channel, 'Sold')} on #{day.strftime(day.year == Time.zone.today.year ? '%B %-d' : '%B %-d, %Y')}",
          party: tickets.size,
          seats: tickets.map { |ticket| ticket.seat.label }.to_sentence,
          types: tickets.map { |ticket| ticket.ticket_tier.name }.uniq.to_sentence,
          total: helpers.number_to_currency(order.total_cents / 100.0),
          tickets: tickets.map { |ticket| { id: ticket.id, seat_id: ticket.seat_id, label: ticket.seat.label, tier_id: ticket.ticket_tier_id } },
          subscriber: subscribers.include?(order.ticket_purchase_id),
          url: manage_ticket_order_path(order),
          refund_url: (manage_ticket_order_refund_path(order) if order.total_cents.to_i.positive? && order.status.in?(%w[paid partially_refunded]))
        } ]
      end
    end

    def set_listing
      @listing = Current.organization.ticket_listings.includes(:production, show: :location).find(params[:id])
    end
  end
end
