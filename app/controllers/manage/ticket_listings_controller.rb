# frozen_string_literal: true

module Manage
  # Ticketing's Shows: the productions selling tickets (each opens its
  # production's ticketing page, ProductionTicketingsController), and running
  # each date — its numbers and guests, prices and seats, sales window, fee
  # switch, discount codes.
  class TicketListingsController < Manage::TicketingBaseController
    STATUS_ACTIONS = {
      "on_sale" => %w[draft paused closed],
      "paused" => %w[on_sale],
      "closed" => %w[on_sale paused]
    }.freeze

    GUEST_FILTERS = %w[all waiting in comps refunded].freeze
    # A date's Settings, a tab each with its own Save.
    # A date's tabs, laid out as its production's are (Tim, 2026-11-13).
    # "sales" is Basic info (when it sells, the order limit) and "page" the
    # ticket page; the keys stay as they were so old links keep working.
    # 1.4's Seating tab follows, where it was: at the end.
    SETTINGS = { "sales" => "Basic info", "tickets" => "Tickets", "fees" => "Fees and taxes", "comps" => "Comps", "refunds" => "Refunds", "donations" => "Donations",
                 "codes" => "Discount codes", "products" => "Products", "page" => "Ticket page", "transfers" => "Transferring tickets", "seating" => "Seating" }.freeze
    # The headings the sections sit under in the side list and the phone's
    # sheet (SectionNavHelper#section_groups).
    SETTINGS_GROUPS = { "sales" => "What you sell", "tickets" => "What you sell", "products" => "What you sell", "codes" => "What you sell", "seating" => "What you sell",
                        "fees" => "Money", "comps" => "Money", "refunds" => "Money", "donations" => "Money", "page" => "Buyers' pages", "transfers" => "Buyers' pages" }.freeze

    before_action :set_listing, only: %i[show guests door_list edit update change_status destroy create_code update_code destroy_code export_codes import_codes cancel
                                           change_review tell_change mark_change_told outside_sales add_product remove_product tier_availability]
    before_action :set_settings_section, only: %i[edit update]

    # Productions first: every production selling tickets, by its next date.
    def index
      org = Current.organization
      ids = org.ticket_listings.distinct.pluck(:production_id) | ProductionTicketing.where(organization: org).pluck(:production_id)
      upcoming = Ticketing::ComingUp.new(org).upcoming
      @next_dates = upcoming.group(:production_id).minimum("shows.date_and_time")
      @productions = org.productions.where(id: ids).includes(:production_ticketing, wide_image_attachment: :blob).to_a
                        .sort_by { |production| [ @next_dates[production.id] ? 0 : 1, @next_dates[production.id] || Time.current, production.name ] }
      # Each production's next date and the few after it, as on Ticketing's home page.
      @coming_up = Ticketing::ComingUp.by_production(org).index_by { |row| row.production.id }
    end

    # One show's tickets: the numbers (Ticketing::ListingStats), the guest
    # list, and what to do next.
    def show
      @stats = Ticketing::ListingStats.of(@listing)
      @guest_filter = params[:guests].presence_in(GUEST_FILTERS) || "all"
      @query = params[:q].to_s.strip
      @guest_orders = guest_orders(@guest_filter, @query)
      @waitlist_count = @listing.waitlist_entries.live.count
      # What phones did while working the door with no connection, and how
      # much of it is still to look at (Manage::TicketDoorActionsController).
      @door_action_count = @listing.door_actions.count
      @door_actions_to_look_at = @door_action_count.positive? ? @listing.door_actions.to_look_at.count : 0
      # Who bought each product, for its row on the Products card.
      @product_buyers = @listing.ticket_order_items.sold.includes(:ticket_order, :ticket_source).order(:id).group_by(&:name)
      @product_offers = TicketProductAdds.offers(@listing)
    end

    # Everyone holding tickets, as a spreadsheet.
    def guests
      require "csv"
      csv = CSV.generate do |rows|
        rows << [ "Name", "Email", "Phone", "Order", "Tickets", "Ticket types", "Products", "Checked in", "How", "Note" ]
        guest_orders("all", "").each do |order|
          held = held_tickets(order)
          rows << [ order.buyer_name, order.buyer_email, order.buyer_phone, order.code, held.size,
                    held.group_by(&:ticket_tier).map { |tier, ts| "#{ts.size} #{tier.name}" }.join("; "),
                    order.ticket_order_items.select(&:sold?).map(&:label).join("; "),
                    held.count(&:checked_in?), Ticketing::ListingStats::CHANNELS.fetch(order.channel, order.channel),
                    order.note ]
        end
      end
      send_data csv, type: "text/csv", filename: "guests-#{@listing.slug}.csv"
    end

    # The guest list on paper, by last name, for a door with no signal.
    def door_list
      @rows = guest_orders("all", "").map do |order|
        held = held_tickets(order)
        { name: order.buyer_name.presence || "No name", count: held.size, inside: held.count(&:checked_in?),
          tiers: held.group_by(&:ticket_tier).map { |tier, ts| "#{ts.size} × #{tier.name}" }.join(", "),
          products: order.ticket_order_items.select(&:sold?).map(&:label).join(", "),
          code: order.code, comp: order.channel == "comp" }
      end.sort_by { |row| [ row[:name].split.last.to_s.downcase, row[:name].downcase ] }
      render layout: false
    end

    def edit; end

    # Tickets sold on other sites (Ticket Tailor, Eventbrite), by ticket type
    # and site. Each type's seats here shrink by its count
    # (Ticketing::Inventory#outside), and each site's Show Financials row is
    # fed from them (TicketOutsideSales), so settlement already has the
    # numbers. A new site becomes a ticket source for the whole organization.
    # The ⋯ menu on a ticket type's row: on sale, marked sold out, or hidden,
    # for this date only (TicketTier#availability).
    def tier_availability
      tier = @listing.ticket_tiers.active.find(params[:tier_id])
      availability = params[:availability].to_s
      unless TicketTier::AVAILABILITIES.include?(availability)
        redirect_to manage_ticket_listing_path(@listing), alert: "Pick on sale, sold out, or hidden."
        return
      end

      tier.update!(availability: availability)
      words = { "on_sale" => "is back on sale", "sold_out" => "is marked sold out", "unlisted" => "is hidden from the ticket page" }
      redirect_to manage_ticket_listing_path(@listing), notice: "#{tier.name} #{words[availability]} for this date."
    end

    def outside_sales
      org = Current.organization
      rows = params.fetch(:sales, {}).to_unsafe_h
      new_rows = rows.delete("new")
      new_name = params[:new_source_name].to_s.squish
      if new_name.present?
        source = org.ticket_sources.find_by("LOWER(name) = ?", new_name.downcase) || org.ticket_sources.create!(name: new_name, position: org.ticket_sources.count)
        source.restore! if source.archived?
        rows[source.id.to_s] = new_rows || {}
      end
      TicketOutsideSales.record!(@listing, rows)
      total = @listing.inventory.outside_sold
      # The day's worksheet (Settle up) opens the same modal and comes back to
      # itself; the show's money changed, so its confirm mark goes dark again.
      from_day = params[:return_to].to_s.start_with?("/manage/money/settle-up/")
      @listing.show.show_financials&.update!(data_confirmed: false) if from_day && @listing.show.show_financials&.data_confirmed?
      back = from_day ? params[:return_to] : manage_ticket_listing_path(@listing)
      redirect_to back,
                  notice: total.positive? ? "#{helpers.pluralize(total, 'ticket')} sold elsewhere, off this show's seats." : "No tickets sold elsewhere."
    rescue ActiveRecord::RecordInvalid => e
      redirect_to manage_ticket_listing_path(@listing), alert: e.record.errors.full_messages.to_sentence
    end

    # A product paid for outside an order: added to one of the show's orders,
    # or for a buyer from another site, under their name (TicketProductAdds).
    def add_product
      org = Current.organization
      for_order = params[:for] == "order"
      paid_on = for_order ? params[:paid_on].to_s : "elsewhere"
      source = nil
      if paid_on == "elsewhere"
        new_name = params[:new_source_name].to_s.squish
        source = if params[:source_id] == "new" && new_name.present?
          found = org.ticket_sources.hand_made.find_by("LOWER(name) = ?", new_name.downcase) || org.ticket_sources.create!(name: new_name, position: org.ticket_sources.count)
          found.restore! if found.archived?
          found
        elsif params[:source_id].present? && params[:source_id] != "new"
          org.ticket_sources.hand_made.active.find_by(id: params[:source_id])
        end
      end
      order = (@listing.ticket_orders.paid_like.find_by(id: params[:order_id]) if for_order)
      if for_order && order.nil?
        return redirect_to manage_ticket_listing_path(@listing, anchor: "products"), alert: "Choose whose order it goes on."
      end

      amount = params[:amount].to_s.strip
      item = TicketProductAdds.add!(listing: @listing, product_id: params[:product_id], quantity: params[:quantity], paid_on: paid_on, by: Current.user,
                                    order: order, source: source, amount_cents: (TicketOutsideSales.dollars_to_cents(amount) if amount.present?),
                                    buyer_name: params[:buyer_name], buyer_email: params[:buyer_email])
      who = item.ticket_order.buyer_name.presence || "their order"
      redirect_to manage_ticket_listing_path(@listing, anchor: "products"), notice: "#{item.label} added for #{who}. It's on the door's To deliver list."
    rescue TicketProductAdds::Error => e
      redirect_to manage_ticket_listing_path(@listing, anchor: "products"), alert: e.message
    rescue ActiveRecord::RecordInvalid => e
      redirect_to manage_ticket_listing_path(@listing, anchor: "products"), alert: e.record.errors.full_messages.to_sentence
    end

    def remove_product
      item = @listing.ticket_order_items.find(params[:item_id])
      TicketProductAdds.remove!(item)
      redirect_to params[:return_to].to_s.start_with?("/manage/ticketing/") ? params[:return_to] : manage_ticket_listing_path(@listing, anchor: "products"),
                  notice: "#{item.label} removed."
    rescue TicketProductAdds::Error => e
      redirect_to manage_ticket_listing_path(@listing, anchor: "products"), alert: e.message
    end

    def update
      return update_comps if @section == "comps"
      return update_own_codes if @section == "codes"
      return update_refunds if @section == "refunds"
      return update_transfers if @section == "transfers"
      return update_waitlist if @section == "sales" && params[:waitlist].present?
      return update_donations if @section == "donations"

      return update_pwyc_box if @section == "tickets" && params[:pwyc_box].present?

      attrs = listing_params
      notice = "Saved."
      # The Tickets tab's switch: this date's own prices, or the production's.
      if @section == "tickets" && (setup = @listing.production_ticketing)
        own = params.dig(:ticket_listing, :own_prices) == "1"
        if own && @listing.inherits_tiers
          give_own_prices!
          notice = "Saved. This date has its own prices now; changes to the production's won't reach it."
        elsif !own && !@listing.inherits_tiers
          use_production_prices!(setup)
          return redirect_to(settings_path(@section), notice: "This date uses #{helpers.possessive(@listing.production.name)} prices again.")
        elsif !own
          return redirect_to(settings_path(@section), notice: notice)
        end
      end

      if attrs[:minimum_age] == :invalid
        return redirect_to(settings_path(@section), alert: "Type an age from 1 to 99.")
      end
      if @section == "seating" && @listing.seats_in_use?
        was = @listing.effective_seat_chart
        @listing.assign_attributes(attrs)
        @listing.remove_instance_variable(:@effective_seat_chart) if @listing.instance_variable_defined?(:@effective_seat_chart)
        if !@listing.seated? || @listing.effective_seat_chart != was
          @listing.restore_attributes
          return redirect_to(settings_path(@section), alert: "Seats on this date are sold. It keeps #{was.name} until those tickets are refunded or moved.")
        end
      end

      way = params.dig(:ticket_listing, :pricing_way).to_s.presence_in(PricingWay::WAYS)
      if @listing.update(attrs)
        # This date's own way (Pay what you can, Tim 2026-12-19), once it has its own prices.
        if @section == "tickets" && way && !@listing.inherits_tiers && way != PricingOptions.for(@listing).pricing
          begin
            PricingWay.switch!(@listing, to: way)
            notice = "Saved. This date is priced #{way == 'fixed' ? 'at a fixed price' : 'Pay what you can'}."
          rescue PricingWay::Error => e
            return redirect_to(settings_path(@section), alert: e.message)
          end
        end
        # This date's own ticket types, painted onto its chart.
        if @section == "seating" && !@listing.inherits_tiers && (map = Ticketing::ZoneMap.parse(params[:zone_map]))
          @listing.remove_instance_variable(:@effective_seat_chart) if @listing.instance_variable_defined?(:@effective_seat_chart)
          chart = @listing.seated? ? @listing.effective_seat_chart : nil
          Ticketing::ZoneMap.save!(@listing.ticket_tiers.active.reject(&:bundle?).sort_by { |t| [ t.position, t.id ] }, [ chart ], map) if chart
        end
        redirect_to settings_path(@section), notice: notice
      else
        flash.now[:alert] = @listing.errors.full_messages.to_sentence
        render :edit, status: :unprocessable_content
      end
    end

    # Put on sale, pause, resume, close sales. Cancelling (with refunds) is
    # its own flow.
    def change_status
      to = params[:status].to_s
      unless STATUS_ACTIONS.fetch(to, []).include?(@listing.status)
        redirect_to manage_ticket_listing_path(@listing), alert: "That can't be done from here." and return
      end

      attrs = { status: to }
      attrs[:on_sale_at] = nil if to == "on_sale" && @listing.on_sale_at&.future? && params[:now] == "1"
      @listing.update!(attrs)
      redirect_back_or_to manage_ticket_listing_path(@listing), notice: status_notice(to)
    end

    def destroy
      if @listing.destroy
        redirect_to manage_production_ticketing_path(@listing.production), notice: "Removed #{@listing.display_title} from Ticketing."
      else
        redirect_to settings_path("sales"), alert: @listing.errors.full_messages.to_sentence
      end
    end

    def create_code
      code = Current.organization.ticket_discount_codes.new(code_params.merge(ticket_listing: @listing))
      if code.save
        # A date with a code of its own is on its own codes (TicketListing#own_codes).
        @listing.update!(own_codes: true) unless @listing.own_codes?
        redirect_to settings_path("codes"), notice: "Added #{code.code}."
      else
        redirect_to settings_path("codes"), alert: code.errors.full_messages.to_sentence
      end
    end

    # The Codes tab's ⋯ menu (DiscountCodeCsv): this date's codes as a
    # spreadsheet, and a spreadsheet's codes added to this date only.
    def export_codes
      codes = @listing.ticket_discount_codes.where(active: true).order(:code)
      send_data DiscountCodeCsv.export(codes), filename: "#{ticket_listing_file_stem}-discount-codes.csv", type: "text/csv"
    end

    def import_codes
      result = DiscountCodeCsv.import(organization: Current.organization, ticket_listing: @listing, file: params[:file], text: params[:text])
      @listing.update!(own_codes: true) if result.added.any? && !@listing.own_codes?
      redirect_to settings_path("codes"), (result.ok? ? :notice : :alert) => result.summary
    end

    # "stargazers-2026-11-21", for a file about this date.
    def ticket_listing_file_stem
      "#{@listing.production.name.parameterize}-#{@listing.show.date_and_time.to_date.iso8601}"
    end

    # The Donations tab: this date's own donation settings (the override on:
    # its own words and amounts, or none requested), or the ones above it
    # (DonationSettings).
    def update_donations
      @listing.update!(DonationSettings.own_attributes(params.require(:ticket_listing)))
      notice = case @listing.donation_mode
      when "request" then "Saved. This date has its own donation settings."
      when "none" then "Saved. No donation is requested on this date."
      else "Saved. This date uses the donation settings above it."
      end
      redirect_to settings_path("donations"), notice: notice
    end

    # The Codes tab's switch: this date's own codes instead of the production's.
    # Basic info's Waitlist card: this date's own rules (the override on),
    # or the ones above it (WaitlistRules).
    def update_waitlist
      raw = params.fetch(:waitlist, {}).permit(:own, :enabled, :way, :hold_minutes)
      own = raw[:own] == "1"
      @listing.update!(waitlist_rules: own ? WaitlistRules.attributes(raw) : nil)
      redirect_to settings_path("sales"), notice: own ? "Saved. This date has its own waitlist settings." : "Saved. This date uses the waitlist settings above it."
    end

    # The Refunds tab: this date's own refund policy (the override on), or
    # the one above it (off: every field cleared), as a production's does.
    def update_refunds
      raw = params.require(:ticket_listing)
      attrs = if raw[:own_refund_policy] == "1"
        chosen = RefundPolicy.attributes_for(RefundPolicy.choice_from(raw), raw[:refund_days]) || {}
        chosen.reverse_merge(refund_window_hours: nil).merge(refund_fees: raw[:refund_fees] == "1" && RefundPolicy.choice_from(raw).to_s != "none", refund_policy_note: raw[:refund_policy_note].to_s.strip.presence)
      else
        { refund_policy: nil, refund_window_hours: nil, refund_fees: nil, refund_policy_note: nil }
      end
      @listing.update!(attrs)
      notice = @listing.refund_policy.present? ? "Saved. This date has its own refund policy." : "Saved. This date uses the refund policy above it."
      redirect_to settings_path("refunds"), notice: notice
    end

    # Transferring tickets: this date's own answers (the override on), or
    # the ones above it (off: every column cleared). TransferRules.
    def update_transfers
      raw = params.require(:ticket_listing)
      own = raw[:own_transfers] == "1"
      @listing.update!(TransferRules.attributes_from(raw, own: own))
      redirect_to settings_path("transfers"),
                  notice: own ? "Saved. This date has its own settings for transferring tickets." : "Saved. This date uses the settings for transferring tickets above it."
    end

    def update_own_codes
      own = params.dig(:ticket_listing, :own_codes) == "1"
      @listing.update!(own_codes: own)
      name = helpers.possessive(@listing.production.name)
      redirect_to settings_path("codes"), notice: own ? "This date uses its own codes; #{name} don't work on it." : "This date uses #{name} codes."
    end

    # A code's row: who sees it beside the ticket link (the select, on its
    # own), or Edit's modal with every field of Add (Tim, 2026-11-24).
    def update_code
      code = @listing.ticket_discount_codes.find(params[:code_id])
      if params[:ticket_discount_code].present?
        if code.update(code_params)
          redirect_to settings_path("codes"), notice: "Saved #{code.code}."
        else
          redirect_to settings_path("codes"), alert: code.errors.full_messages.to_sentence
        end
      else
        shared_with = params[:shared_with].to_s.presence_in(TicketDiscountCode::SHARED_WITH)
        code.update!(shared_with: shared_with) if shared_with
        redirect_to settings_path("codes"), notice: "#{code.code} is shared with #{code.shared_with_words}."
      end
    end

    # Codes that have been used are switched off, never deleted: orders keep
    # saying which code they used.
    def destroy_code
      code = @listing.ticket_discount_codes.find(params[:code_id])
      if code.ticket_orders.exists?
        code.update!(active: false)
      else
        code.destroy!
      end
      redirect_to settings_path("codes"), notice: "#{code.code} no longer works."
    end

    # A show already canceled on the calendar whose buyers still hold tickets:
    # refund them now (from the show's cancel screen in Shows & Events, where
    # canceling happens).
    def cancel
      cancel_path = manage_cancel_show_form_path(@listing.production, @listing.show)
      if @listing.status == "canceled" || show_started? || !@listing.show.canceled
        redirect_to cancel_path and return
      end

      count = TicketShowCancellation.orders(@listing).count
      TicketShowCancellation.start!(@listing, subject: params[:subject], body: params[:body], by: Current.user)
      redirect_to cancel_path, notice: "Refunds are on their way to #{helpers.pluralize(count, 'ticket buyer')}."
    end

    # The show moved after people bought: who to tell, and the email they'll
    # get (editable), before anything goes out.
    def change_review
      unless TicketShowChange.pending?(@listing)
        redirect_to manage_ticket_listing_path(@listing), notice: "Everyone who bought knows the show's date, time, and place." and return
      end

      @draft = TicketShowChange.draft(@listing)
    end

    def tell_change
      count = TicketShowChange.orders(@listing).count
      redirect_to manage_ticket_listing_path(@listing) and return if count.zero?
      if params[:subject].blank? || params[:body].blank?
        redirect_to manage_ticket_listing_change_path(@listing), alert: "Write a subject and a message first." and return
      end

      TicketShowChange.start!(@listing, subject: params[:subject], body: params[:body])
      redirect_to manage_ticket_listing_path(@listing), notice: "Emailing #{helpers.pluralize(count, 'buyer')} about the change."
    end

    def mark_change_told
      count = TicketShowChange.mark_told!(@listing)
      redirect_to manage_ticket_listing_path(@listing), notice: "Marked #{helpers.pluralize(count, 'buyer')} as told. No emails went out."
    end

    private

    def show_started?
      @listing.show.date_and_time <= Time.current
    end

    def held_tickets(order)
      order.tickets.select { |t| Ticket::SOLD_STATUSES.include?(t.status) }
    end

    # The show's orders for the guest list, narrowed by a filter and a search.
    def guest_orders(filter, query)
      orders = @listing.ticket_orders.where(status: TicketOrder::WAS_PAID)
                       .includes(:ticket_order_items, tickets: %i[ticket_tier ticket_pass bundle_tier]).order(:buyer_name, :id).to_a
      if query.present?
        q = query.downcase
        orders = orders.select { |o| [ o.buyer_name, o.buyer_email, o.code ].compact.any? { |v| v.downcase.include?(q) } }
      end
      case filter
      when "waiting" then orders.select { |o| held_tickets(o).any? { |t| !t.checked_in? } }
      when "in" then orders.select { |o| held_tickets(o).any?(&:checked_in?) }
      when "comps" then orders.select { |o| o.channel == "comp" && held_tickets(o).any? }
      when "refunded" then orders.select { |o| o.status.in?(%w[refunded partially_refunded exchanged]) }
      # Everyone holding tickets, and anyone holding only a product (a bottle
      # bought on another site, added from this page).
      else orders.select { |o| held_tickets(o).any? || o.ticket_order_items.any?(&:sold?) }
      end
    end

    # Scoped to the current org: a bare find here would reach another org's show.
    def set_listing
      @listing = Current.organization.ticket_listings.find(params[:id])
    end

    # This date's ticket types stop following the production's: the copies
    # it holds become its own, to edit here.
    # On a chart, each keeps the rows its production's type sold (and a
    # lower price stays good in the same types), so the date's seats go on
    # selling and its map can then be painted for itself.
    def give_own_prices!
      @listing.take_own_prices!
    end

    # Back to the production's: this date's own types go (kept only where a
    # ticket was sold on one), and fresh copies of the production's take over.
    def use_production_prices!(setup)
      # Its put-away types too, or they'd come back beside the production's.
      own = @listing.ticket_tiers.where(archived_at: nil).to_a
      @listing.update!(inherits_tiers: true)
      own.each(&:retire!)
      ProductionTicketingSync.sync!(@listing, setup)
    end

    # This date's Pay what you can box (manage/pricing/pwyc_box), while it
    # has its own prices.
    def update_pwyc_box
      tier = @listing.ticket_tiers.active.pay_what_you_can.first
      return redirect_to(settings_path("tickets"), alert: "This date isn't priced Pay what you can.") unless tier && !@listing.inherits_tiers

      PricingWay.save_box!(@listing, tier, params.fetch(:pwyc, {}))
      redirect_to settings_path("tickets"), notice: "Saved. #{PricingOptions.for(@listing.reload).from_words}."
    rescue PricingWay::Error => e
      redirect_to settings_path("tickets"), alert: e.message
    end

    # The Comps tab: this date's own comp rules (the switch on), or the ones
    # it follows, its production's or the box office's (CompRules).
    def update_comps
      raw = params.require(:ticket_listing).permit(:own_comps, *CompRules::PARAMS)
      own = raw[:own_comps] == "1"
      @listing.update!(CompRules.attributes_from(raw, own: own).merge(own_comps: own))
      CompRequest.close_turned_off!(@listing.organization)
      notice = own ? "Saved. This date has its own comp rules. #{@listing.comp_rules_words(contracted: helpers.comp_contracted?(@listing.production, listing: @listing), names: helpers.comp_side_names(@listing.production, listing: @listing), on_date: true)}" : "Saved. This date uses #{@listing.comp_rules_source == :production ? "#{helpers.possessive(@listing.production.name)} comp rules" : "your box office's comp rules"}."
      redirect_to settings_path("comps"), notice: notice
    end

    def set_settings_section
      @section = params[:section].presence || "sales"
      redirect_to settings_path("sales") unless SETTINGS.key?(@section)
    end

    def settings_path(section)
      manage_edit_ticket_listing_path(@listing, section: section)
    end

    def settings_sections
      SETTINGS.map { |key, label| { key: key, label: label, path: settings_path(key), group: SETTINGS_GROUPS[key] } }
    end
    helper_method :settings_sections

    def status_notice(to)
      { "on_sale" => "On sale.", "paused" => "Sales paused.", "closed" => "Online sales closed." }.fetch(to)
    end

    def listing_params
      permitted = params.require(:ticket_listing).permit(
        :title, :on_sale_at, :off_sale_at, :members_on_sale_at, :max_per_order, :fee_mode, :cash_tax, :price_display, :low_stock_threshold,
        :door_note, :age_note, :accessibility_note, :sell_products, :seating_mode, :seat_chart_id, :performers,
        ticket_tiers_attributes: %i[id name price quantity admits bundle_of_tier_id description position sells_at benefit_value _destroy]
      )
      permitted[:performers] = TicketListing.performer_names(permitted[:performers]) if permitted.key?(:performers)
      permitted[:fee_mode] = permitted[:fee_mode].presence if permitted.key?(:fee_mode)
      permitted[:cash_tax] = permitted[:cash_tax].presence if permitted.key?(:cash_tax)
      permitted[:price_display] = permitted[:price_display].presence if permitted.key?(:price_display)
      permitted[:seating_mode] = permitted[:seating_mode].presence if permitted.key?(:seating_mode)
      permitted[:seat_chart_id] = Current.organization.seat_charts.find_by(id: permitted[:seat_chart_id])&.id if permitted.key?(:seat_chart_id)
      # One choice (Tim, 2026-12-08): general admission, or a chart, which
      # says by itself whether it is all seats or seats and standing.
      if (choice = params.dig(:ticket_listing, :seating_choice)).present?
        # A date sells on one of its own room's charts (or keeps the one it has).
        picked = SeatChart.usable.where(location_space_id: @listing.show.location_space_id).or(SeatChart.where(id: @listing.seat_chart_id)).find_by(id: choice)
        permitted.merge!(seating_mode: picked ? picked.kind : "general", seat_chart_id: picked&.id)
      end
      permitted[:max_per_order] = permitted[:max_per_order].presence if permitted.key?(:max_per_order)
      permitted[:low_stock_threshold] = permitted[:low_stock_threshold].presence if permitted.key?(:low_stock_threshold)
      # The Page tab's ages: the production's, all ages here, or an age.
      # The one override switch on each box (manage/ticketing/own_switch): off,
      # the date follows its production again, so what the box covers is
      # cleared. (A disabled box sends none of its fields.)
      raw = params[:ticket_listing]
      permitted.merge!(fee_mode: nil, cash_tax: nil, price_display: nil) if raw[:own_fees] == "0"
      permitted.merge!(max_per_order: nil, low_stock_threshold: nil) if raw[:own_orders] == "0"
      permitted.merge!(seating_mode: nil, seat_chart_id: nil) if raw[:own_seating] == "0"
      permitted.merge!(title: nil, door_note: nil, accessibility_note: nil, performers: []) if raw[:own_page] == "0"
      if raw[:own_colors] == "0"
        permitted.merge!(HasPageColors.attributes_from(nil))
      elsif raw[:page_colors]
        permitted.merge!(HasPageColors.attributes_from(raw[:page_colors]))
      end
      if raw[:own_ages] == "0"
        permitted.merge!(minimum_age: nil, age_note: nil)
      elsif (choice = params.dig(:ticket_listing, :age_choice))
        permitted[:age_note] = raw[:age_note].to_s.strip.presence if raw.key?(:age_note)
        permitted[:minimum_age] = AgeLimit.value_for(choice, params.dig(:ticket_listing, :age_other), inherit: true)
      end
      if permitted[:ticket_tiers_attributes]
        permitted[:ticket_tiers_attributes] = tier_attributes(permitted[:ticket_tiers_attributes])
      end
      permitted
    end

    # Prices typed as dollars; a sold tier asked to go is archived instead, so
    # its tickets keep their tier.
    def tier_attributes(rows)
      rows.to_h.transform_values do |row|
        row = row.to_h
        # A row sent with only its id (a move in the list, a Remove) keeps
        # its price and seats: only what was sent is changed.
        if row.key?("price")
          price = row.delete("price").to_s.delete("$,").strip
          row["price_cents"] = price.empty? ? 0 : (BigDecimal(price) * 100).round.to_i
        end
        row["quantity"] = row["quantity"].presence if row.key?("quantity")
        row["admits"] = row["admits"].presence || 1 if row.key?("admits")
        row["bundle_of_tier_id"] = row["bundle_of_tier_id"].presence if row.key?("bundle_of_tier_id")
        if row["_destroy"] == "1" && row["id"].present? &&
           @listing.tickets.where(ticket_tier_id: row["id"]).or(@listing.tickets.where(bundle_tier_id: row["id"])).exists?
          row.delete("_destroy")
          row["archived_at"] = Time.current
        end
        row
      end
    rescue ArgumentError
      raise ActionController::BadRequest, "Prices must be numbers"
    end

    # A code limited to some ticket types keeps only this date's own.
    def code_params
      attrs = TicketDiscountCode.attributes_from_form(params.require(:ticket_discount_code).permit(*TicketDiscountCode::FORM_FIELDS))
      attrs[:ticket_tier_ids] = @listing.ticket_tiers.where(id: attrs[:ticket_tier_ids]).order(:position, :id).pluck(:id) if attrs[:ticket_tier_ids].present?
      attrs
    end
  end
end
