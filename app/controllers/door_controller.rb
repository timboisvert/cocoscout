# frozen_string_literal: true

# The door on show night, on a phone or tablet. /door lists the shows someone
# can work; /door/<listing> scans tickets, finds people by name or order code,
# checks in whole parties, and (box office and managers) sells and comps at
# the door. Door people aren't always members of the theater — staff, or any
# CocoScout user granted access in Ticketing settings — so this lives outside
# /manage. Signed-in only; access is checked against the show's organization.
class DoorController < ApplicationController
  layout "door"

  before_action :set_listing, except: %i[index tap_to_pay tap_to_pay_token]
  before_action -> { require_level(:box_office) }, only: %i[sell card card_status card_cancel use_pass tap tap_fees tap_connection_token tap_settle]
  before_action :set_card_sale, only: %i[card card_status card_cancel tap tap_fees tap_settle]
  before_action :refuse_ahead, only: %i[check_in check_in_order use_pass fulfill]

  # The shows whose door is open, with the counts that matter, then
  # tonight's later shows waiting for theirs to open, then everything coming
  # up (Tim, 2026-10-23, undoing 2026-10-18's "no coming dates"). Every one
  # opens: before its door opens the box office sells ahead there and nobody
  # is checked in (TicketListing#door_ahead?).
  #
  # Someone who works the door at several organizations picks one first:
  # each with how many shows it has on now. One organization skips that.
  def index
    @organizations = TicketingDoorAccess.organizations_for(Current.user).to_a
    now = Time.current
    on_now_everywhere = DoorTonight.listings_for(Current.user, at: now).sort_by { |listing| listing.show.date_and_time }
    @organization = @organizations.one? ? @organizations.first : @organizations.find { |org| org.id.to_s == params[:organization].to_s }
    unless @organization
      @on_now_by_organization = on_now_everywhere.group_by(&:organization_id)
      @next_by_organization = @organizations.to_h { |org| [ org.id, DoorTonight.listings([ org.id ]).where("shows.date_and_time > ?", now).first ] }
      render :choose and return
    end

    # Shows people are arriving for lead, in the big pink card; the other open
    # doors follow, small (Tim, 2026-10-24).
    @on_now = on_now_everywhere.select { |listing| listing.organization_id == @organization.id }
                               .sort_by { |listing| [ DoorTonight.arriving?(listing, at: now) ? 0 : 1, listing.show.date_and_time ] }
    @arriving_ids = @on_now.select { |listing| DoorTonight.arriving?(listing, at: now) }.map(&:id)
    today = DoorTonight.listings([ @organization.id ]).includes(:organization, :production, show: %i[location space_rental])
                       .where(shows: { date_and_time: now..DoorTonight.night_ends(now) }).to_a
    @later_tonight = (today - @on_now).select { |listing| DoorTonight.phase(listing, at: now) == :before }
    @coming_up = DoorTonight.listings([ @organization.id ]).includes(:organization).where("shows.date_and_time > ?", DoorTonight.night_ends(now)).limit(12).to_a
    # The same numbers the door shows (TicketDoor#counts), so the two pages agree.
    @counts = @on_now.to_h { |listing| [ listing.id, TicketDoor.new(listing, Current.user).counts ] }
  end

  def show
    @ahead = @listing.door_ahead?
    @counts = door.counts
    @tiers = @listing.door_tiers
    # A date sold by seat: whoever sells picks the seats, best available or on the map.
    if @listing.seated? && TicketingDoorAccess.at_least?(@level, :box_office) && (seat_tiers = @tiers.reject(&:bundle?)).any?
      @seat_payload = Ticketing::Seating.new(@listing).payload(tiers: seat_tiers)
    end
    @offers = @listing.door_product_offers
    # The Donation line in Sell, while donations are requested at this door.
    @donation_settings = DonationSettings.for(@listing)
    @orders = parties
    @pass_holders_searchable = !@ahead && pass_holdings_for_show.exists?
  end

  # Everyone with a ticket, one row per party, for the list to refresh.
  def list
    render partial: "door/list", locals: { orders: parties, listing: @listing }
  end

  # The products still to deliver, for the door page to refresh.
  def deliveries
    render partial: "door/deliveries", locals: { listing: @listing }
  end

  # A bottle delivered to the table: the whole line.
  def fulfill
    item = @listing.ticket_order_items.sold.find(params[:item_id])
    item.update!(fulfilled_quantity: item.quantity, fulfilled_at: Time.current, fulfilled_by: Current.user)
    render json: { ok: true, message: "#{item.label} delivered", counts: door.counts }
  end

  def check_in
    render json: result_json(door.check_in(params[:code]))
  end

  # A tap on a party's row checks in one person (one: 1); its All button,
  # everyone still out; a ticket's Check in in the party sheet, that ticket
  # (ticket_id).
  def check_in_order
    order = @listing.ticket_orders.paid_like.find(params[:order_id])
    if params[:ticket_id].present?
      return render json: result_json(door.admit(order.tickets.find(params[:ticket_id])))
    end

    # holder: the party tapped, where the order's tickets were transferred (TicketDoorParty).
    holder = params[:holder].presence
    if params[:one].present?
      result = door.check_in_next(order, holder: holder)
      return render json: result_json(result) if result

      party = TicketDoorParty.find(order, holder)
      return render json: { kind: "already", message: "Everyone on this order is already in", holder: party.name,
                            party: party.line, items: items_json(party), counts: door.counts }
    end

    results = door.check_in_order(order, holder: holder)
    admitted = results.select { |r| r.kind == :admitted }
    party = TicketDoorParty.find(order.reload, holder)
    render json: { kind: admitted.any? ? "admitted" : "already",
                   message: admitted.any? ? "Admitted #{admitted.size} — #{party.name || order.code}" : "Everyone on this order is already in",
                   holder: party.name, party: party.line, items: items_json(party),
                   note: (party.received? ? "#{party.notes.first} · #{order.code}" : nil),
                   # The banner's Uncheck takes back the whole tap.
                   ticket_id: admitted.any? ? admitted.map { |r| r.ticket.id }.join(",") : nil,
                   counts: door.counts }
  end

  # A party's sheet (Tim, 2026-11-16), opened by tapping its name: each
  # ticket in or out, with Check in or Uncheck, and everyone at once.
  def party
    order = @listing.ticket_orders.paid_like.includes(tickets: [ :ticket_tier, :ticket_pass, :bundle_tier, :transfer, { checked_in_by: :default_person } ]).find(params[:order_id])
    render partial: "door/party_sheet", locals: { order: order, party: TicketDoorParty.find(order, params[:holder]), listing: @listing, ahead: @listing.door_ahead? }
  end

  # Check-ins taken back (TicketDoor#uncheck): the tickets named (ticket_id,
  # one or several joined by commas: a banner's Uncheck), or everyone on an
  # order (order_id).
  def uncheck
    tickets = if params[:order_id].present?
      door.party_tickets(@listing.ticket_orders.paid_like.find(params[:order_id]), params[:holder]).where(status: "checked_in").to_a
    else
      @listing.tickets.where(id: params[:ticket_id].to_s.split(",").map(&:strip).compact_blank).to_a
    end
    taken = door.uncheck(tickets)
    order = taken.first&.ticket_order || tickets.first&.ticket_order
    party = order && (TicketDoorParty.of_ticket((taken.first || tickets.first).reload) || TicketDoorParty.find(order.reload, nil))
    who = party && (party.name || order.code)
    message = if taken.empty? then "Nobody to uncheck there"
    elsif taken.size == 1 then [ "Unchecked", who ].compact.join(" — ")
    else [ "Unchecked #{taken.size}", who ].compact.join(" — ")
    end
    render json: { ok: taken.any?, message: message, party: party&.line, counts: door.counts }
  end
  # The iOS and Android scanners' Undo on a fresh scan calls this address.
  alias_method :undo, :uncheck

  # The door list filters on the page; pass holders aren't on it, so the
  # filter box asks here for them alone (passes_only).
  def search
    q = params[:q].to_s.strip
    passes_only = params[:passes_only].present?
    @orders = if q.length < 2 || passes_only
      []
    else
      scope = @listing.ticket_orders.paid_like.includes(:ticket_order_items, tickets: %i[ticket_tier ticket_pass bundle_tier transfer]).order(:buyer_name)
      like = "%#{TicketOrder.sanitize_sql_like(q)}%"
      # Whoever a ticket was transferred to is found by their own name and email.
      held = Ticket.where(ticket_listing_id: @listing.id).where.not(ticket_transfer_id: nil)
                   .where("tickets.holder_name ILIKE :q OR tickets.holder_email ILIKE :q", q: like)
      scope.where(code: q.upcase)
           .or(scope.where("ticket_orders.buyer_name ILIKE ?", like))
           .or(scope.where("ticket_orders.buyer_email ILIKE ?", like))
           .or(scope.where(id: held.select(:ticket_order_id)))
           .limit(20).to_a
    end
    @holdings = q.length < 2 ? [] : pass_holders(q)
    render partial: "door/search_results", locals: { orders: @orders, query: q, listing: @listing, holdings: @holdings, passes_only: passes_only }
  end

  # Someone with a punch card or season pass at the door: a credit becomes
  # their tickets, checked in at once (TicketPassCredits).
  def use_pass
    holding = TicketPassHolding.active.where(organization_id: @listing.organization_id).find(params[:holding_id])
    order = TicketPassCredits.use!(holding, listing: @listing, people: params[:people] || 1, by: Current.user, at_door: true)
    redirect_to door_path(@listing), notice: "#{holding.holder_name.presence || 'Pass holder'}: #{helpers.pluralize(order.tickets.size, 'ticket')} from their pass, checked in."
  rescue TicketPassCredits::Error => e
    redirect_to door_path(@listing), alert: e.message
  end

  def stats
    render json: door.counts
  end

  # The guest list as the page saves it on the phone, to work from with no
  # connection (TicketDoorGuestList): all of it, or with since, the time of
  # the phone's last copy, only what changed. It carries a fresh token for
  # the page's requests, since a page the app kept may be days old.
  def guest_list
    since = begin
      params[:since].present? ? Time.zone.iso8601(params[:since].to_s) : nil
    rescue ArgumentError
      nil
    end
    list = TicketDoorGuestList.new(@listing, Current.user, level: @level, helpers: helpers).as_json(since: since)
    render json: list.merge(csrf_token: form_authenticity_token)
  end

  # What the phone did with no connection, sent once it is back
  # (TicketDoorActions): each action applied once, in order by the phone's
  # time, and what did not add up kept for the date's list in Ticketing.
  # Nothing is refused, before the date opens for check-in or after.
  def apply_actions
    sent = params[:actions].is_a?(Array) ? params[:actions] : []
    applied = TicketDoorActions.new(@listing, Current.user, level: @level, device_id: params[:device_id], device_name: device_words).apply(sent)
    done = applied.map(&:client_id)
    # An action that can't be read is answered too, so the phone lets it go.
    unread = sent.first(TicketDoorActions::MAX_PER_BATCH).filter_map { |row| row.respond_to?(:[]) && row[:id].to_s.presence }.uniq - done
    render json: { results: applied.map(&:as_result) + unread.map { |id| { id: id, outcome: "ignored", needs_look: false, note: nil } },
                   to_look_at: applied.count(&:to_look_at?), more: sent.size > TicketDoorActions::MAX_PER_BATCH,
                   counts: door.counts }
  end

  # Selling to someone at the door: cash and comps are recorded and checked
  # in on the spot; card or phone pay holds the seats and shows a QR code the
  # buyer scans to pay on their own phone (card); tap holds them and takes
  # the buyer's card on the door phone itself (TapToPay, in the app only).
  def sell
    quantities = params[:quantities].respond_to?(:each_pair) ? params[:quantities].each_pair.to_h { |k, v| [ k.to_s, v.to_s ] } : {}
    products = params[:products].respond_to?(:each_pair) ? params[:products].each_pair.to_h { |k, v| [ k.to_s, v.to_s ] } : {}
    kind = params[:kind].presence_in(%w[card tap cash comp]) || "cash"
    # The Donation line: with the tickets, or (no tickets picked) by itself.
    donation_cents = (params[:donation].to_s.delete("$, ").to_f * 100).round
    return sell_donation(kind, donation_cents) if donation_cents.positive? && quantities.values.none? { |v| v.to_i.positive? }
    raise TicketCheckout::Error, "A comp carries no donation. Record the donation by itself." if kind == "comp" && donation_cents.positive?

    # Seats picked for them (best available, or on the map): the seats say
    # how many of each ticket type, whatever the rows held.
    seat_ids, by_tier = Ticketing::Seating.picked_by_tier(@listing, params[:seat_ids])
    if seat_ids.any?
      raise TicketCheckout::Error, "One of those seats isn't sold as any ticket type." if by_tier.key?(nil)

      quantities = by_tier.to_h { |tier, ids| [ tier.id.to_s, ids.size.to_s ] }
    end
    seats = seat_ids.presence
    accessible = seats.present? && params[:accessible] == "1"
    # Pay what you can (Tim, 2026-12-19): the amount for each ticket, chosen
    # with the buyer, for a card; what they paid in all, for cash.
    pwyc_each = PricingOptions.cents_from(params[:pwyc_amount])
    pwyc_cash = PricingOptions.cents_from(params[:pwyc_cash_total])
    pwyc_tier = @listing.ticket_tiers.active.pay_what_you_can.first
    if pwyc_tier && kind == "tap" && quantities[pwyc_tier.id.to_s].to_i.positive? && pwyc_each.nil?
      raise TicketCheckout::Error, "Choose how much for each ticket first."
    end

    if kind == "tap"
      order = TapToPay.start!(listing: @listing, quantities: quantities, products: products, buyer_name: params[:buyer_name],
                              buyer_email: params[:buyer_email], user: Current.user, client_ip: request.remote_ip, donation_cents: donation_cents,
                              seats: seats, accessible: accessible, amount_cents: pwyc_each)
      return redirect_to(door_tap_path(@listing, token: order.token))
    end
    if kind == "card"
      # Their name and email the door typed, if any; on their own phone they
      # fill in the rest (ahead, as online: both required there).
      name = params[:buyer_name].to_s.squish.presence
      email = params[:buyer_email].to_s.strip.downcase.presence
      # With no amount chosen here, they choose it on their own phone.
      order = TicketCheckout.start!(listing: @listing, quantities: quantities, channel: "door_card", at_door: true,
                                    client_ip: request.remote_ip, seats: seats, accessible: accessible, amount_cents: pwyc_each)
      order.update!(buyer_name: name, buyer_email: (email if email&.match?(URI::MailTo::EMAIL_REGEXP)), issued_by: Current.user)
      TicketCheckout.set_items!(order, products) if products.values.any? { |v| v.to_i.positive? }
      # They answer "cover the fees?" on their own phone, at checkout.
      Ticketing::Donations.set!(order, amount_cents: donation_cents) if donation_cents.positive?
      return redirect_to(door_card_path(@listing, token: order.token))
    end

    # Checked before anything is sold: a donation refused after the sale
    # would show an error over tickets that are already in.
    Ticketing::Donations.check_cash!(@listing, donation_cents) if donation_cents.positive?
    sale = -> { door.sell(quantities, kind: kind, buyer_name: params[:buyer_name], buyer_email: params[:buyer_email], products: products,
                                pwyc_total_cents: pwyc_cash || (pwyc_each && pwyc_tier && pwyc_each * quantities[pwyc_tier.id.to_s].to_i),
                                pwyc_in_all: pwyc_cash.present?) }
    order = seats ? Ticketing::SeatPlan.with(seats, accessible: accessible, &sale) : sale.call
    Ticketing::Donations.record_cash!(listing: @listing, amount_cents: donation_cents, by: Current.user, order: order) if donation_cents.positive?
    count = order.tickets.size
    extras = order.ticket_order_items.sum(:quantity)
    sold = extras.positive? ? "#{count} and #{helpers.pluralize(extras, 'product')}" : count.to_s
    cash = helpers.number_to_currency((order.total_cents + donation_cents) / 100.0)
    cash = "#{cash} cash, #{helpers.number_to_currency(donation_cents / 100.0)} of it a donation" if donation_cents.positive?
    cash = "#{cash} cash" unless donation_cents.positive?
    notice = if @listing.door_ahead?
      kind == "cash" ? "Sold #{sold} ahead — collect #{cash}. Their tickets are on the way to #{order.buyer_email}." : "Comped #{count} ahead. Their tickets are on the way to #{order.buyer_email}."
    else
      kind == "cash" ? "Sold #{sold} at the door — collect #{cash}." : "Comped #{count} and checked them in."
    end
    # On a date sold by seat, the seats they were given.
    seat_labels = order.tickets.includes(:seat).sort_by { |t| [ t.seat&.row_label.to_s, t.seat&.number.to_i, t.id ] }.filter_map(&:seat_label).uniq
    notice = "#{notice} #{seat_labels.one? ? 'Seat' : 'Seats'}: #{seat_labels.to_sentence}." if @listing.seated? && seat_labels.any?
    redirect_to door_path(@listing), notice: notice
  rescue TicketCheckout::Error, TapToPay::Error, Ticketing::Donations::Error => e
    redirect_to door_path(@listing), alert: e.message
  rescue Stripe::StripeError => e
    Rails.logger.error("[door sell] #{e.class}: #{e.message}")
    redirect_to door_path(@listing), alert: "That sale couldn't start. Nothing was charged; try again or take it another way."
  end

  # The door phone taking the tap: the app's Terminal SDK collects the card
  # against this order's PaymentIntent, then tells tap_settle.
  def tap
    return redirect_to(door_path(@listing), notice: "Paid. #{card_paid_message}") if @sale.paid?
    # A donation in the sale: the person giving answers "cover the fees?"
    # first, with the phone in their hand, then it takes the tap.
    return render(:tap_fees) if @sale.fees_open? && !@sale.over?

    # The app makes the PaymentIntent with these, as a reader at the
    # organization's Terminal Location.
    @payment = @sale.alone? ? TapToPay.donation_payment_params(@sale.purchase) : TapToPay.payment_params(@order)
    @location_id = TapToPay.location_for(@listing.organization)
    @can_accept_terms = TapToPay.can_accept_terms?(Current.user)
    @receipt_url = sale_receipt_url
  end

  # The fee choice, from the screen the door hands over: one of two buttons.
  def tap_fees
    covered = params[:covered] == "1"
    donation = @sale.donation
    if @sale.alone?
      Ticketing::Donations.change_page!(@sale.purchase, amount_cents: donation.amount_cents, covered: covered)
    else
      Ticketing::Donations.set!(@order, amount_cents: donation.amount_cents, covered: covered)
    end
    redirect_to door_tap_path(@listing, token: @sale.token)
  rescue Ticketing::Donations::Error => e
    redirect_to door_path(@listing), alert: e.message
  end

  # Tap to Pay on iPhone in the app (Apple 3.5, 3.6, 4.3): set it up
  # (Apple's terms, then the guide), see how it's doing, find the guide
  # again. For the people who can sell at a door that has it.
  def tap_to_pay
    @organizations = TapToPay.organizations_for(Current.user)
    raise ActiveRecord::RecordNotFound if @organizations.empty?

    @organization = @organizations.find { |org| org.id.to_s == params[:organization].to_s } || @organizations.first
    @can_accept_terms = TapToPay.can_accept_terms?(Current.user)
    @location_id = TapToPay.location_for(@organization)
  rescue TapToPay::Error, Stripe::StripeError => e
    @location_error = e.message
  end

  # Terminal's token for warming up before a sale (Apple 1.5): the same as a
  # sale's, for an organization whose door this person can sell at.
  def tap_to_pay_token
    organization = TapToPay.organizations_for(Current.user).find { |org| org.id.to_s == params[:organization_id].to_s }
    raise ActiveRecord::RecordNotFound unless organization

    render json: { secret: TapToPay.connection_token(organization) }
  rescue TapToPay::Error, Stripe::StripeError => e
    render json: { error: e.message }, status: :unprocessable_content
  end

  # The app's Terminal SDK connects with this.
  def tap_connection_token
    render json: { secret: TapToPay.connection_token(@listing.organization) }
  rescue TapToPay::Error, Stripe::StripeError => e
    render json: { error: e.message }, status: :unprocessable_content
  end

  # The app says the tap went through: check with Stripe and settle.
  def tap_settle
    if @sale.alone?
      TapToPay.settle_donation!(@sale.purchase, payment_intent_id: params[:payment_intent_id])
    else
      TapToPay.settle!(@order, payment_intent_id: params[:payment_intent_id])
    end
    render json: { status: "paid", message: card_paid_message, counts: door.counts }
  rescue TapToPay::Error, Stripe::StripeError => e
    render json: { status: "pending", error: e.message }, status: :unprocessable_content
  end

  # The door phone while the buyer pays on theirs: a QR code that opens
  # checkout for this order, and the total.
  def card
    return redirect_to(door_path(@listing), notice: "Paid. #{card_paid_message}") if @sale.paid?

    # A donation by itself pays at its own checkout; with tickets, at theirs.
    @checkout_url = @sale.alone? ? tickets_donation_purchase_url(token: @sale.token) : tickets_checkout_url(token: @order.token)
  end

  def card_status
    status = if @sale.paid? then "paid"
    elsif @sale.over? then "expired"
    else "pending"
    end
    render json: { status: status, message: (card_paid_message if status == "paid"), counts: door.counts }
  end

  # They changed their mind: the seats go back.
  def card_cancel
    @sale.cancel!
    redirect_to door_path(@listing), notice: "Canceled. Nothing was charged."
  end

  private

  # Live credit passes covering this show whose holder matches a search.
  def pass_holders(query)
    like = "%#{TicketPassHolding.sanitize_sql_like(query)}%"
    pass_holdings_for_show.includes(:ticket_pass)
                          .where("ticket_pass_holdings.holder_name ILIKE :q OR ticket_pass_holdings.holder_email ILIKE :q", q: like)
                          .limit(10).to_a.select(&:usable?)
  end

  def pass_holdings_for_show
    TicketPassHolding.active.joins(ticket_pass: :coverages)
                     .where(organization_id: @listing.organization_id, ticket_pass_coverages: { production_id: @listing.production_id })
                     .where(ends_on: @listing.show.date_and_time.to_date..)
  end

  # Alphabetical by name; nameless (a door sale) at the end by order code.
  def parties
    @listing.ticket_orders.paid_like.includes(:ticket_order_items, tickets: %i[ticket_tier ticket_pass bundle_tier transfer])
            .order(Arel.sql("LOWER(COALESCE(NULLIF(ticket_orders.buyer_name, ''), 'zzzz')), ticket_orders.id")).to_a
  end

  # The sale a card is being taken for: an order, or a donation by itself (DoorSale).
  def set_card_sale
    @sale = DoorSale.find!(@listing, params[:token])
    @order = @sale.order
  end

  def card_paid_message
    donation = @sale.donation&.reload
    gift = donation&.paid? ? helpers.number_to_currency(donation.total_cents / 100.0) : nil
    return "A #{gift} donation, paid by card." if @sale.alone?

    count = @order.tickets.where(status: Ticket::SOLD_STATUSES).count
    with = gift ? ", with a #{gift} donation" : ""
    return "#{helpers.pluralize(count, 'ticket')} paid by card#{with}, checked in." if @order.tickets.where(status: "checked_in").exists?

    starts = @listing.door_ahead? ? ", which starts #{helpers.check_in_starts_words(@listing)}" : ""
    "#{helpers.pluralize(count, 'ticket')} paid by card#{with}. They're on the list for check-in#{starts}."
  end

  # The receipt a tap ends with (Apple 5.10): the order's, or the donation's own page.
  def sale_receipt_url
    @sale.alone? ? tickets_donation_url(token: @sale.donation.token) : tickets_order_receipt_url(token: @order.token)
  end

  # A donation with no ticket, from Sell: cash is recorded on the spot; a
  # card is taken on their own phone ("Scan to pay") or tapped on this one.
  def sell_donation(kind, donation_cents)
    case kind
    when "cash"
      email = params[:buyer_email].to_s.strip.downcase
      donation = Ticketing::Donations.record_cash!(listing: @listing, amount_cents: donation_cents, by: Current.user, donor_name: params[:buyer_name],
                                                   donor_email: (email if email.match?(URI::MailTo::EMAIL_REGEXP)))
      redirect_to door_path(@listing), notice: "Recorded a #{helpers.number_to_currency(donation.total_cents / 100.0)} cash donation — collect it."
    when "tap"
      purchase = TapToPay.start_donation!(listing: @listing, amount_cents: donation_cents, user: Current.user)
      redirect_to door_tap_path(@listing, token: purchase.token)
    when "card"
      purchase = Ticketing::Donations.start_page!(organization: @listing.organization, amount_cents: donation_cents, listing: @listing, channel: "door_card", by: Current.user)
      redirect_to door_card_path(@listing, token: purchase.token)
    else
      redirect_to door_path(@listing), alert: "A comp carries no donation. Take the donation by card or cash."
    end
  end

  # Nobody is checked in, and nothing handed over, before the door opens
  # (Tim, 2026-10-23); the box office can still sell ahead.
  def refuse_ahead
    return unless @listing.door_ahead?

    message = "Check-in starts #{helpers.check_in_starts_words(@listing)}."
    respond_to do |format|
      format.json { render json: { kind: "not_open", message: message, counts: door.counts }, status: :forbidden }
      format.any { redirect_to door_path(@listing), alert: message }
    end
  end

  # Found by id, then judged against its own organization: someone without
  # door access there gets a plain not-found.
  def set_listing
    @listing = TicketListing.includes(:organization, :production, show: %i[location location_space]).find(params[:listing_id])
    @level = TicketingDoorAccess.level_for(Current.user, @listing.organization)
    use_time_zone_of(@listing.organization)
    profile = @listing.organization.ticketing_profile
    raise ActiveRecord::RecordNotFound unless @level && profile&.enabled?
  end

  def require_level(needed)
    return if TicketingDoorAccess.at_least?(@level, needed)

    respond_to do |format|
      format.json { render json: { error: "Only box office can do that" }, status: :forbidden }
      format.html { redirect_to door_path(@listing), alert: "Selling at the door needs box office access." }
    end
  end

  def door
    @door ||= TicketDoor.new(@listing, Current.user)
  end

  # Which phone, for the record of what it sent: "iPhone app 1.5", "Android browser".
  def device_words
    ua = request.user_agent.to_s
    kind = [ "iPad", "iPhone", "Android" ].find { |name| ua.include?(name) } ||
           { "Macintosh" => "Mac", "Windows" => "Windows" }.find { |mark, _| ua.include?(mark) }&.last || "Computer"
    return "#{kind} browser" unless turbo_native_app?

    [ kind, "app", NativeAppVersion.version(ua) ].compact.join(" ")
  end

  # What the banner shows after a scan: who, the result, how much of their
  # party is in, and anything they pre-bought (a bottle) with a Delivered tap.
  def result_json(result)
    return transferred_json(result) if result.kind == :transferred

    ticket = result.ticket
    order = ticket&.ticket_order
    here = order && order.ticket_listing_id == @listing.id
    party = here ? TicketDoorParty.of_ticket(ticket) : nil
    {
      kind: result.kind,
      message: result.message,
      holder: ticket && (ticket.holder_name.presence || order.buyer_name),
      seat: ticket&.seat_label,
      access: order&.access_request&.words,
      order_code: order&.code,
      ticket_id: ticket&.id,
      # "2 of 3 checked in" for a party of several; nothing for a single ticket.
      party: party&.line,
      items: party ? items_json(party) : [],
      # A ticket someone else holds now: who it came from, and the order it is on.
      note: (party&.received? ? "#{party.notes.first} · #{order.code}" : nil),
      counts: door.counts
    }
  end

  # The copy of a ticket that stopped working when it was transferred: the
  # banner says so in the "already" color, names who holds the ticket that
  # works, and admits nobody.
  def transferred_json(result)
    words = TicketTransfers.scan_words(result.transfer)
    { kind: "transferred", message: words[:message], lines: [ words[:title], words[:message], words[:detail] ], scan: words[:scan], items: [], counts: door.counts }
  end

  def items_json(party)
    party.items.map do |item|
      { id: item.id, label: item.label, fulfilled: item.fulfilled?, fulfill_url: door_fulfill_path(@listing, item_id: item.id) }
    end
  end
end
