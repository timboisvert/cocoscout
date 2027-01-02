# frozen_string_literal: true

# Buying tickets, no sign-in. Picking tickets on a show's page holds the seats
# for ten minutes (TicketCheckout) and opens checkout at /tickets/checkout/<token>.
#
# Payment is Stripe's Payment Element on our own page — cards, Apple Pay,
# Google Pay, Link — so it works inside an embed too. The PaymentIntent is
# only created once the buyer's details are in (pay), on CocoScout's own
# account like course and contract money, and the order settles when Stripe
# says the money arrived (webhook, or the buyer's return here — whichever is
# first). Free orders skip Stripe.
class TicketCheckoutsController < ApplicationController
  include TicketingEmbeddable
  include VerifiedBuyer
  include PaysOverTime

  allow_unauthenticated_access
  # Buying never rides on a signed-in session: the order's secret token is the
  # key. And inside a theater's own website (the embed) browsers don't send
  # our session cookie, so a forgery token could never verify there.
  skip_forgery_protection only: %i[create pay items donation amount apply_gift_certificate remove_gift_certificate]

  # Nobody loads checkout, types their details and pays this fast; a script
  # posting straight through does.
  MIN_SECONDS_TO_PAY = 3
  # Gift certificate codes that didn't work, counted per address and per
  # checkout for an hour: past this many, the answer is "wait", whatever the
  # code. A buyer mistypes once or twice; a guesser doesn't stop.
  GIFT_MISSES_PER_HOUR = 5

  before_action :set_order, except: :create
  # A season or pass being paid over time: its seats are held, and nothing about it changes here anymore.
  before_action :stop_if_paying_over_time, only: %i[items donation amount apply_gift_certificate remove_gift_certificate pay]

  def create
    # A filled-in honeypot (tickets/_bot_trap): no seats held, nothing to learn.
    if params[:website].present?
      Rails.logger.warn("[TicketCheckouts] honeypot tripped on start ip=#{request.remote_ip}")
      return redirect_to(tickets_event_path(org: params[:org], event: params[:event], **embed_params))
    end

    profile, = TicketingProfile.at_address(params[:org])
    listing = profile && profile.organization.ticket_listings.find_by(slug: params[:event])
    raise ActiveRecord::RecordNotFound unless listing && (profile.enabled? || preview_viewer?(profile.organization))

    seat_ids = Array(params[:seat_ids]).map(&:to_i).reject(&:zero?).uniq
    # Seats picked on the map, plus any standing room typed beside it.
    quantities = seat_ids.any? ? requested_quantities.merge(quantities_for_seats(listing, seat_ids)) { |_k, typed, picked| (typed.to_i + picked).to_s } : requested_quantities
    # "Need a wheelchair space?": so many spaces and companions, all of one ticket type.
    quantities = { params[:access_tier].to_s => access_places_param.values.sum.to_s } if access_places_param
    order = TicketCheckout.start!(listing: listing, quantities: quantities, code: params[:code],
                                  client_ip: request.remote_ip, referrer: request.referer, replacing: params[:hold],
                                  via: cookies[ShortLinksController::COOKIE], campaign: cookies[TicketsController::CAMPAIGN_COOKIE],
                                  seats: seat_ids.presence, accessible: params[:accessible] == "1", access_places: access_places_param,
                                  membership: current_membership(listing.organization),
                                  amount_cents: pwyc_amount_param)
    redirect_to tickets_checkout_path(token: order.token, **embed_params)
  rescue TicketCheckout::Error => e
    redirect_to tickets_event_path(org: params[:org], event: params[:event], code: params[:code].presence, **embed_params), alert: e.message
  end

  def show
    return redirect_to(tickets_order_path(token: @order.token, **embed_params)) if @order.paid?

    # A season or pass paid over time: the first payment is made and the seats are held.
    if paying_over_time?(@purchase)
      @plan = Ticketing::SeatPayments.plan_for(@purchase)
      return render("ticket_checkouts/held")
    end

    @expired = @order.hold_expired? || @order.status != "pending"
    return if @expired || chose_way_to_pay?(@purchase, tickets_checkout_path(token: @order.token, **embed_params))

    load_ways_to_pay(@purchase)
  end

  # Is this hold still the buyer's? The show's page asks when they come back
  # from checkout, so it can put their tickets back in the pickers. Only the
  # secret token gets an answer, and only about its own order.
  def hold
    holding = @order.ticket_listing.ticket_orders.holding.exists?(id: @order.id)
    render json: {
      holding: holding,
      listing_id: @listing.id,
      quantities: holding ? TicketCheckout.held_quantities(@order).transform_keys(&:to_s) : {},
      code: holding ? @order.ticket_discount_code&.code : nil,
      expires_at: holding ? @order.expires_at.iso8601 : nil
    }
  end

  # The products the buyer added (or took off) on the checkout page. The
  # order is repriced and the page gets its new summary and total.
  def items
    return render(json: { error: "This order can't be changed anymore." }, status: :unprocessable_content) unless @order.pending? && !@order.hold_expired?

    TicketCheckout.set_items!(@order, requested_products)
    @order.reload
    render json: checkout_state.merge(items: @order.ticket_order_items.to_h { |item| [ item.ticket_product_id.to_s, item.quantity ] })
  rescue TicketCheckout::Error => e
    render json: { error: e.message }, status: :unprocessable_content
  end

  # The Donation box on the checkout page (Ticketing::Donations): an amount,
  # the answer to "cover the fees?", "No donation today", or starting over.
  # The page gets the box again with the new summary and total.
  def donation
    return render(json: { error: "This order can't be changed anymore." }, status: :unprocessable_content) unless @order.pending? && !@order.hold_expired?

    if params[:decline].present?
      Ticketing::Donations.decline!(@order)
    elsif params[:clear].present?
      Ticketing::Donations.set!(@order, amount_cents: 0)
    else
      covered = params.key?(:covered) ? ActiveModel::Type::Boolean.new.cast(params[:covered]) : nil
      Ticketing::Donations.set!(@order, amount_cents: (params[:amount].to_s.delete("$, ").to_f * 100).round, covered: covered)
    end
    @order.reload
    box = DonationCheckout.new(@order)
    render json: checkout_state.merge(donation_html: render_to_string(partial: "ticket_checkouts/donation", formats: [ :html ], locals: { box: box }),
                                      donation_waiting: box.waiting_words.to_s)
  rescue Ticketing::Donations::Error => e
    render json: { error: e.message }, status: :unprocessable_content
  end

  # The Pay what you can box on the checkout page (PayWhatYouCanCheckout):
  # an amount for each ticket, or the answer to "cover the fees?". The page
  # gets the box again with the new summary and total.
  def amount
    return render(json: { error: "This order can't be changed anymore." }, status: :unprocessable_content) unless @order.pending? && !@order.hold_expired?

    # "Change amount": the amounts again, with nothing changed until one is chosen.
    if params[:change].present?
      box = PayWhatYouCanCheckout.new(@order)
      return render(json: checkout_state.merge(pwyc_html: render_to_string(partial: "ticket_checkouts/pay_what_you_can", formats: [ :html ], locals: { box: box, changing: true }),
                                               pwyc_waiting: "Choose what you would like to pay for each ticket above."))
    end

    if params.key?(:covered)
      TicketCheckout.choose_fees!(@order, ActiveModel::Type::Boolean.new.cast(params[:covered]))
    else
      cents = PricingOptions.cents_from(params[:amount])
      raise TicketCheckout::Error, "Enter an amount, like 15 or 15.50." if cents.nil?

      TicketCheckout.choose_amount!(@order, cents)
    end
    @order.reload
    box = PayWhatYouCanCheckout.new(@order)
    render json: checkout_state.merge(pwyc_html: render_to_string(partial: "ticket_checkouts/pay_what_you_can", formats: [ :html ], locals: { box: box }),
                                      pwyc_waiting: box.waiting_words.to_s,
                                      donation_html: render_to_string(partial: "ticket_checkouts/donation", formats: [ :html ], locals: { box: DonationCheckout.new(@order) }))
  rescue TicketCheckout::Error => e
    render json: { error: e.message }, status: :unprocessable_content
  end

  # A gift certificate's code, typed on the checkout page: it pays as much
  # of the total as it has, and the card pays the rest (TicketGiftCertificates).
  def apply_gift_certificate
    if gift_misses >= GIFT_MISSES_PER_HOUR
      Rails.logger.warn("[TicketCheckouts] gift certificate tries capped order=#{@order.id} ip=#{request.remote_ip}")
      return render(json: { error: "Too many codes tried. Please wait an hour and try again." }, status: :too_many_requests)
    end

    TicketGiftCertificates.apply!(payable, params[:code])
    @order.reload
    render json: checkout_state
  rescue TicketGiftCertificates::Error => e
    count_gift_miss
    render json: { error: e.message }, status: :unprocessable_content
  end

  def remove_gift_certificate
    TicketGiftCertificates.remove!(payable)
    @order.reload
    render json: checkout_state
  rescue TicketGiftCertificates::Error => e
    render json: { error: e.message }, status: :unprocessable_content
  end

  # The buyer's details are in: record them, then either finish a free order
  # or hand back the PaymentIntent's client secret for Stripe to confirm.
  def pay
    return render(json: { redirect: tickets_order_path(token: @order.token, **embed_params) }) if @order.paid?
    return render(json: { error: "Your hold on these seats ran out. Please start again." }, status: :unprocessable_content) if @order.hold_expired? || @order.status != "pending"
    return render(json: { error: "Please check your details and try again." }, status: :unprocessable_content) unless human_pace?

    # At the door (the buyer paying on their own phone) the details are
    # optional, and a name the door typed in stays unless they give one.
    # Sold ahead of the door opening it's presale, and asks what online does.
    at_door = @order.channel == "door_card" && !@listing.door_ahead?
    buyer = params.permit(:buyer_name, :buyer_email, :buyer_phone)
    @order.assign_attributes(buyer_name: buyer[:buyer_name].to_s.squish.presence || (@order.buyer_name if at_door),
                             buyer_email: buyer[:buyer_email].presence, buyer_phone: buyer[:buyer_phone].to_s.strip.presence)
    if !@order.valid? || (!at_door && (@order.buyer_name.blank? || @order.buyer_email.blank?))
      message = at_door ? "Check your email address, or leave it blank." : "Add your name and a valid email so we can send your tickets."
      return render(json: { error: message }, status: :unprocessable_content)
    end
    # The mailing list boxes they ticked (FollowCheckout); never at the door.
    boxes = FollowCheckout.boxes_for(@order.organization, production: @order.ticket_listing&.production, at_door: at_door)
    if boxes.any?
      chosen = FollowCheckout.chosen_ids(params, boxes)
      @order.assign_attributes(follow_list_ids: chosen, marketing_opt_in: chosen.any?)
    end
    # A Pay what you can amount, or the fee question, isn't answered yet.
    if (waiting = PayWhatYouCanCheckout.new(@order).waiting_words)
      return render(json: { error: waiting.sub(" above.", " first.") }, status: :unprocessable_content)
    end
    # A donation is requested here and the choice isn't made yet (DonationCheckout).
    if (waiting = DonationCheckout.new(@order).waiting_words)
      return render(json: { error: waiting.sub(" above.", " first.") }, status: :unprocessable_content)
    end
    @order.save!
    # "Send these tickets as a gift": who they go to, and when (TicketTransfers).
    begin
      TicketTransfers.save_gift!(@order, params[:gift]&.permit(:on, :name, :email, :message, :when, :at, :hide_price))
    rescue TicketTransfers::Error => e
      return render(json: { error: e.message }, status: :unprocessable_content)
    end
    # Their access needs for the visit (accessibility plan §4), on every show's order.
    if params.key?(:access_request_keys) || params.key?(:access_note)
      TicketOrderAccessRequest.record!(@purchase ? @purchase.ticket_orders.to_a : [ @order ], keys: params[:access_request_keys], note: params[:access_note])
    end
    # Every show's order in the checkout belongs to the same buyer.
    if @purchase
      @purchase.ticket_orders.where.not(id: @order.id).update_all(buyer_name: @order.buyer_name, buyer_email: @order.buyer_email,
                                                                  buyer_phone: @order.buyer_phone, follow_list_ids: @order.follow_list_ids,
                                                                  marketing_opt_in: @order.marketing_opt_in, updated_at: Time.current)
    end

    # A season or pass paid over time: the payments agreed to, and the box to keep the card for next season.
    if @purchase && (error = agree_to_way_to_pay(@purchase, email: @order.buyer_email, name: @order.buyer_name))
      return render(json: { error: error }, status: :unprocessable_content)
    end

    # Nothing for a card to pay (free, or a gift certificate covers it all).
    if payable.card_cents.zero?
      settle!
      return render(json: { redirect: tickets_order_path(token: @order.token, **embed_params) })
    end

    render json: { client_secret: payment_intent.client_secret }
  rescue Stripe::StripeError => e
    Rails.logger.error("[TicketCheckouts] order #{@order.id}: #{e.message}")
    render json: { error: "We couldn't reach our payment processor. Please try again." }, status: :bad_gateway
  end

  # Stripe sends the buyer back here. The webhook is the source of truth, but
  # settle now too so the page tells the truth straight away.
  def done
    if intent_id.present? && !@order.paid?
      intent = Stripe::PaymentIntent.retrieve(intent_id)
      if intent.status == "succeeded"
        settle!(payment_intent_id: intent.id, charge_id: intent.latest_charge, amount_cents: intent.amount)
        if payable.reload.status == "canceled"
          return redirect_to(tickets_event_path(org: @ticketing_profile.slug, event: @listing.slug, **embed_params),
                             alert: "Your order changed while you were paying, so we refunded that payment. Please start again.")
        end
      elsif intent.status == "requires_payment_method"
        return redirect_to(tickets_checkout_path(token: @order.token, **embed_params), alert: "That payment didn't go through. Please try another way to pay.")
      end
    end
    # Paid over time, the seats are held and the tickets come with the last payment: the checkout says so.
    return redirect_to(tickets_checkout_path(token: @order.token, **embed_params)) if paying_over_time?(@purchase)

    redirect_to tickets_order_path(token: @order.token, **embed_params)
  rescue Stripe::StripeError => e
    Rails.logger.error("[TicketCheckouts] done for order #{@order.id}: #{e.message}")
    redirect_to tickets_order_path(token: @order.token, **embed_params)
  end

  private

  # The amount a Pay what you can buyer chose on the ticket page, for each
  # ticket: an offered amount's button, or another amount typed in dollars.
  def pwyc_amount_param
    raw = params[:pwyc_other].presence || params[:pwyc_amount].presence
    return nil unless raw

    PricingOptions.cents_from(raw) || raise(TicketCheckout::Error, "Enter an amount, like 15 or 15.50.")
  end

  # { tier_id => count } from the ticket page's pickers — plain strings only.
  # Seats picked on the map: one ticket of the type that sells each seat.
  def quantities_for_seats(listing, seat_ids)
    tiers = listing.ticket_tiers.active.reject(&:bundle?).select(&:selling?)
    seats = Seat.where(id: seat_ids).index_by(&:id)
    counts = Hash.new(0)
    seat_ids.each do |id|
      tier = Ticketing::ZoneMap.owner(tiers, seats[id.to_i])
      raise TicketCheckout::Error, "One of those seats isn't for sale." unless tier
      counts[tier.id.to_s] += 1
    end
    counts.transform_values(&:to_s)
  end

  # { "wheelchair" => 1, "companion" => 1 } from the access places window, or nil.
  def access_places_param
    raw = params[:access]
    return nil unless raw.respond_to?(:each_pair)

    wanted = Ticketing::Inventory::ACCESS_PLACES.to_h { |kind| [ kind, raw[kind].to_i ] }.select { |_, n| n.positive? }
    wanted.presence
  end

  def requested_quantities
    raw = params[:quantities]
    return {} unless raw.respond_to?(:each_pair)

    raw.each_pair.to_h { |tier_id, count| [ tier_id.to_s, count.to_s ] }
  end

  # { product_id => count } from the checkout page's steppers.
  def requested_products
    raw = params[:products]
    return {} unless raw.respond_to?(:each_pair)

    raw.each_pair.to_h { |id, count| [ id.to_s, count.to_s ] }
  end

  # Codes that didn't work this hour, from this address or on this checkout
  # (whichever is worse: a guesser rotating addresses still hits the
  # checkout's own count).
  def gift_misses
    gift_miss_keys.map { |key| Rails.cache.read(key).to_i }.max
  end

  def count_gift_miss
    gift_miss_keys.each do |key|
      Rails.cache.write(key, Rails.cache.read(key).to_i + 1, expires_in: 1.hour)
    end
  end

  def gift_miss_keys
    [ "gift-misses:ip:#{request.remote_ip}", "gift-misses:order:#{@order.token}" ]
  end

  # What the page needs after any change to the order: the summary, the
  # total, and what the card pays (TicketPurchase#card_cents).
  def checkout_state
    paying = payable.reload
    {
      total_cents: paying.total_cents,
      card_cents: paying.card_cents,
      summary_html: render_to_string(partial: "ticket_checkouts/summary", formats: [ :html ], locals: { order: @order })
    }
  end

  def set_order
    @order = TicketOrder.includes(ticket_listing: [ :organization, { show: %i[location location_space] } ], tickets: :ticket_tier)
                        .find_by!(token: params[:token])
    @listing = @order.ticket_listing
    @purchase = @order.ticket_purchase
    @ticketing_profile = TicketingProfile.for(@listing.organization)
    # Checkout wears the date's page colors, as its ticket page does.
    @page_colors = with_embed_colors(PageColors.for(@ticketing_profile, @listing.production_ticketing, @listing))
    use_time_zone_of(@listing.organization)
  end

  # What the buyer pays for: the whole checkout, or (an order from before
  # checkouts held several shows) the order alone.
  def payable
    @purchase || @order
  end

  # The checkout's PaymentIntent (its first order carries the id too).
  def intent_id
    payable.stripe_payment_intent_id.presence || @order.stripe_payment_intent_id
  end

  def settle!(payment_intent_id: nil, charge_id: nil, amount_cents: nil)
    if @purchase
      TicketPurchaseSettlement.settle!(@purchase, payment_intent_id: payment_intent_id, charge_id: charge_id, amount_cents: amount_cents)
    else
      TicketOrderSettlement.settle!(@order, payment_intent_id: payment_intent_id, charge_id: charge_id, amount_cents: amount_cents)
    end
  end

  # One PaymentIntent per order, reused if the buyer tries again, re-priced if
  # the amount somehow moved.
  # The honeypot is empty and the buyer spent a human amount of time here.
  def human_pace?
    if params[:website].present?
      Rails.logger.warn("[TicketCheckouts] honeypot tripped on pay order=#{@order.id} ip=#{request.remote_ip}")
      return false
    end
    return true if @order.created_at <= MIN_SECONDS_TO_PAY.seconds.ago

    Rails.logger.warn("[TicketCheckouts] paid too fast order=#{@order.id} ip=#{request.remote_ip}")
    false
  end

  def stop_if_paying_over_time
    return unless paying_over_time?(@purchase)

    render json: { redirect: tickets_checkout_path(token: @order.token, **embed_params) }
  end

  def payment_intent
    # Paid over time, the card pays the first payment today and is saved for the rest.
    due_now = due_now_cents(payable.card_cents)
    keep_card = @purchase ? keep_card_params(@purchase, email: @order.buyer_email, name: @order.buyer_name) : {}
    if intent_id.present?
      intent = Stripe::PaymentIntent.retrieve(intent_id)
      return intent if intent.amount == due_now && intent.status != "canceled" && intent.try(:setup_future_usage).present? == keep_card.any?
    end

    metadata = { type: "ticket_order", ticket_order_id: @order.id, ticket_order_code: @order.code,
                 organization_id: @order.organization_id, ticket_listing_id: @listing.id }
    metadata = metadata.merge(type: "ticket_purchase", ticket_purchase_id: @purchase.id) if @purchase
    intent = Stripe::PaymentIntent.create(
      {
        # The card pays what a gift certificate didn't.
        amount: due_now,
        **keep_card,
        currency: "usd",
        automatic_payment_methods: { enabled: true },
        description: "#{@listing.display_title} · #{@listing.organization.name}".first(250),
        metadata: metadata,
        # Segregates each org's money flows Stripe-side, like the cash ledger.
        transfer_group: "org_#{@order.organization_id}",
        # The organization's name on the buyer's card statement.
        **StatementDescriptor.params_for(@listing.organization)
      },
      { idempotency_key: @purchase ? "ticket-purchase-#{@purchase.id}-#{due_now}#{'-kept' if keep_card.any?}" : "ticket-order-#{@order.id}-#{@order.card_cents}" }
    )
    # The first order carries the payment's id too, so everything that finds
    # an order by its payment still does.
    (@purchase&.primary_order || @order).update!(stripe_payment_intent_id: intent.id)
    @purchase&.update!(stripe_payment_intent_id: intent.id)
    intent
  end

  def superadmin_viewer?
    authenticated? && Current.user&.superadmin?
  end
  helper_method :superadmin_viewer?

  # A closed box office can be tried by the organization's own managers,
  # and by anyone whose role gives them Ticketing.
  def preview_viewer?(organization)
    authenticated? && organization.present? && OrganizationAccess.allows?(Current.user, organization, :ticketing)
  end
end
