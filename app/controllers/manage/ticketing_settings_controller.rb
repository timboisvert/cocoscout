# frozen_string_literal: true

module Manage
  # Ticketing settings, a routed-section page like Money and Contract settings:
  # the box office itself (its address, who pays fees, the pilot switch), tax
  # on tickets, who can work the door (and Tap to Pay on iPhone there).
  # The Pages tab: the landing page, and the colors of it and the ticket pages.
  #
  # The "Your website" tab (sections/_embed, the code for selling from an
  # organization's own site) is off the list until embeds are ready to offer
  # (Tim, 2026-10-19); the embed pages themselves still work.
  class TicketingSettingsController < Manage::TicketingBaseController
    # The tabs' order (Tim, 2026-11-13): fees and taxes beside the box office,
    # comps left of refunds, the pages just left of sales visibility.
    # 1.4's Rooms and seating follows them, at the end.
    SECTIONS = %w[box_office tax comps refunds donations renewals gift_certificates notifications door transfers page sharing google rooms sets].freeze
    SECTION_LABELS = { "box_office" => "Basic info", "page" => "Pages", "refunds" => "Refunds", "tax" => "Fees and taxes", "notifications" => "Notifications and emails",
                       "door" => "Work the door", "sharing" => "Sales visibility", "comps" => "Comps", "rooms" => "Rooms and seating", "sets" => "Ticket sets",
                       "donations" => "Donations", "google" => "On Google", "renewals" => "Renewals and monthly payments", "gift_certificates" => "Gift certificates",
                       "transfers" => "Transferring tickets" }.freeze
    # The headings the sections sit under in the side list and the phone's
    # sheet (SectionNavHelper#section_groups).
    SECTION_GROUPS = { "box_office" => "Box office", "page" => "Box office", "door" => "Box office", "rooms" => "Box office", "sets" => "Box office", "transfers" => "Box office",
                       "tax" => "Money", "comps" => "Money", "refunds" => "Money", "donations" => "Money", "renewals" => "Money", "gift_certificates" => "Money",
                       "notifications" => "Emails and sharing", "sharing" => "Emails and sharing", "google" => "Emails and sharing" }.freeze
    DEFAULT_SECTION = "box_office"

    before_action :set_section, only: %i[show]

    def show
      @tax = TicketTaxSetting.current(Current.organization) if @section == "tax"
      load_door_access if @section == "door"
      @notifications = TicketingNotifications.new(Current.organization) if @section == "notifications"
      load_rooms if @section == "rooms"
      load_ticket_sets if @section == "sets"
      @google = Ticketing::GoogleReadiness.new(ticketing_profile) if @section == "google"
    end

    # Ticketing's side of one room (RoomTicketingSetting): how tickets in it
    # sell, the chart it opens with, directions for buyers. The room itself is
    # the organization's, on Organization settings → Locations.
    def update_room
      room = LocationSpace.joins(:location).where(locations: { organization_id: Current.organization.id }).find(params[:id])
      setting = RoomTicketingSetting.for(room)
      attrs = params.require(:room_ticketing_setting).permit(:buyer_directions)
      attrs[:buyer_directions] = attrs[:buyer_directions].to_s.strip.presence if attrs.key?(:buyer_directions)
      # One choice (Tim, 2026-12-10): general admission, or seats on the
      # room's default chart, which says by itself whether it is all seats
      # or seats and standing.
      if (choice = params.dig(:room_ticketing_setting, :seating_choice)).present?
        chart = setting.default_seat_chart
        seats = choice == "seats"
        return redirect_to(section_path("rooms"), alert: "Draw a chart for #{room.known_as} first.") if seats && chart.nil?
        return redirect_to(section_path("rooms"), alert: nothing_to_sell(chart)) if seats && !chart.sellable?
        if !seats && setting.seated? && (stuck = setting.dates_with_seats_sold(by_the_room: true)).any?
          return redirect_to(section_path("rooms"), alert: RoomTicketingSetting.seats_sold_words(stuck, chart))
        end

        attrs = attrs.merge(seating_mode: seats ? chart.kind : "general")
      end
      if setting.update(attrs)
        redirect_to section_path("rooms"), notice: "Saved. #{room.known_as} sells #{setting.sells_words.downcase_first}."
      else
        redirect_to section_path("rooms"), alert: setting.errors.full_messages.to_sentence
      end
    end

    # A room's default chart: the one it sells seats on, and the one a
    # production means by "the room's default chart". Dates with seats
    # sold on the chart it has now keep it from changing.
    def default_chart
      room = LocationSpace.joins(:location).where(locations: { organization_id: Current.organization.id }).find(params[:id])
      setting = RoomTicketingSetting.for(room)
      chart = setting.usable_charts.find_by(id: params[:chart_id])
      return redirect_to(section_path("rooms"), alert: "That chart can't be chosen.") unless chart
      return redirect_to(section_path("rooms")) if chart.id == setting.default_seat_chart_id
      return redirect_to(section_path("rooms"), alert: "#{room.known_as} sells seats on its default chart. #{nothing_to_sell(chart)}") if setting.seated? && !chart.sellable?
      if (stuck = setting.dates_with_seats_sold).any?
        return redirect_to(section_path("rooms"), alert: RoomTicketingSetting.seats_sold_words(stuck, setting.default_seat_chart))
      end

      setting.default_to!(chart)
      redirect_to section_path("rooms"), notice: "#{chart.name} is #{room.known_as}'s default chart.#{" #{room.known_as} sells seats on it." if setting.seated?}"
    end

    # One person's or address's Ticketing emails, from its modal on the
    # Notifications tab: a plan (and the emails, for Pick my own), an address
    # added or renamed, or an address removed (TicketingNotifications).
    def update_notifications
      notifications = TicketingNotifications.new(Current.organization)
      key = params[:recipient].to_s
      if params[:remove] == "1"
        notifications.remove_address!(key)
        return redirect_to section_path("notifications"), notice: "#{key.delete_prefix('email:')} won't get Ticketing email any more."
      end

      saved = notifications.save_plan!(key, plan: params[:plan].to_s, kinds: Array(params[:kinds]).compact_blank, email: params[:email])
      plan = TicketingNotifications::PLANS.find { |p| p.key == saved.plan }
      what = saved.plan == "custom" ? "their own pick" : plan.label.downcase_first
      # A manager's sales as they happen are notifications, not emails.
      sends = [ (helpers.pluralize(saved.emailed_kinds.size, "email") if saved.emailed_kinds.any?),
                ("#{helpers.pluralize(saved.notified_kinds.size, 'kind')} as notifications" if saved.notified_kinds.any?) ].compact
      notice = sends.empty? ? "Saved. #{saved.name} gets no Ticketing email." : "Saved. #{saved.name} gets #{what}: #{sends.to_sentence}."
      redirect_to section_path("notifications"), notice: notice
    rescue ArgumentError => e
      redirect_to section_path("notifications"), alert: e.message
    end

    # POST ticketing/settings/open: the organization opens its own box office
    # (Tim, 2026-10-06). The public pages and checkout go live. (Course and
    # contract money already pools for every Pro organization —
    # CocoScoutBalance.pooled?.) Closing it again is a superadmin's call, on
    # the same tab.
    # The Refunds tab: the policy buyers see, for every production that
    # doesn't set its own (RefundPolicy).
    # Basic info's Waitlist card: the rules every production uses unless it
    # overrides them (WaitlistRules).
    def update_waitlist
      ticketing_profile.update!(waitlist_rules: WaitlistRules.attributes(params.fetch(:waitlist, {}).permit(:enabled, :way, :hold_minutes)))
      redirect_to section_path("box_office"), notice: "Waitlist settings saved."
    end

    def update_refunds
      raw = params.require(:ticketing_profile).permit(:refund_choice, :refund_window, :refund_days, :refund_fees, :refund_policy_note)
      attrs = { refund_fees: raw[:refund_fees] == "1" && RefundPolicy.choice_from(raw).to_s != "none", refund_policy_note: raw[:refund_policy_note].to_s.strip.presence }
      attrs.merge!(RefundPolicy.attributes_for(RefundPolicy.choice_from(raw), raw[:refund_days]) || {})

      if ticketing_profile.update(attrs)
        redirect_to section_path("refunds"), notice: "Refund policy saved."
      else
        @section = "refunds"
        flash.now[:alert] = ticketing_profile.errors.full_messages.to_sentence
        render :show, status: :unprocessable_content
      end
    end

    # The Donations tab (Tim, 2026-12-08): whether the box office requests
    # donations, with which words and amounts, and where (DonationSettings).
    # What the thank-you says for a donor's taxes is the organization's own
    # answer (NonprofitStatus), shown on the tab and never set there.
    def update_donations
      raw = params.require(:ticketing_profile)
      attrs = if raw[:donations_enabled] == "1"
        { donations_enabled: true,
          donation_heading: raw[:donation_heading].to_s.squish.first(DonationSettings::HEADING_LIMIT).presence,
          donation_message: raw[:donation_message].to_s.strip.first(DonationSettings::MESSAGE_LIMIT).presence,
          donation_amounts: DonationSettings.amounts_from(raw[:donation_amounts]).presence || DonationSettings::DEFAULT_AMOUNTS,
          donation_cover_fees: raw[:donation_cover_fees] == "1",
          donation_cover_rounding: raw[:donation_cover_rounding].presence_in(TicketDonation::ROUNDINGS) || ticketing_profile.donation_cover_rounding,
          donations_at_checkout: raw[:donations_at_checkout] == "1", donations_at_door: raw[:donations_at_door] == "1", donation_page: raw[:donation_page] == "1",
          # Thank-yous for donors (1.7): the switch is in this form; the list is its own (DonationThankYousController).
          donation_thanks_enabled: raw.key?(:donation_thanks_enabled) ? raw[:donation_thanks_enabled] == "1" : ticketing_profile.donation_thanks_enabled }
      else
        # Off: its words and amounts stay as they were, for when it's on again.
        { donations_enabled: false }
      end

      if ticketing_profile.update(attrs)
        redirect_to section_path("donations"), notice: donations_notice
      else
        @section = "donations"
        flash.now[:alert] = ticketing_profile.errors.full_messages.to_sentence
        render :show, status: :unprocessable_content
      end
    end

    # Renewals and monthly payments (Tim, 2026-12-31; the 1.7 plan's §7):
    # four questions, each off until enabled. What was entered under a
    # question that's off is kept for when it's enabled again.
    def update_renewals
      raw = params.require(:ticketing_profile)
      attrs = { members_renew_on_card: raw[:members_renew_on_card] == "1", members_pay_monthly: raw[:members_pay_monthly] == "1",
                pay_over_time: raw[:pay_over_time] == "1" }
      if raw[:membership_taxed] == "1"
        attrs[:membership_tax] = raw[:membership_tax] == "own" ? "own" : "tickets"
        if attrs[:membership_tax] == "own"
          bps = TicketTaxSetting.to_bps(raw[:membership_tax_percent])
          raise ArgumentError, "Enter the percentage of the membership's own tax, like 10.25." unless bps&.positive?

          attrs.merge!(membership_tax_name: raw[:membership_tax_name].to_s.squish.first(60).presence || "Sales tax", membership_tax_percent: bps / 100.0)
        end
      else
        attrs[:membership_tax] = "none"
      end
      if attrs[:pay_over_time]
        attrs[:pay_over_time_choices] = TicketingProfile::PAY_OVER_TIME_CHOICES & Array(raw[:pay_over_time_choices]).map(&:to_s)
        raise ArgumentError, "Choose at least one way buyers can pay over time." if attrs[:pay_over_time_choices].empty?

        attrs[:pay_over_time_unpaid] = raw[:pay_over_time_unpaid] == "keep" ? "keep" : "refund"
      end
      ticketing_profile.update!(attrs)
      redirect_to section_path("renewals"), notice: "Saved."
    rescue ArgumentError, ActiveRecord::RecordInvalid => e
      redirect_to section_path("renewals"), alert: e.message
    end

    # Transferring tickets (the 1.7 plan's §6): whether buyers can transfer
    # their own tickets, until when, and whether comps can be (TransferRules).
    def update_transfers
      ticketing_profile.update!(TransferRules.attributes_from(params.require(:ticketing_profile)))
      redirect_to section_path("transfers"), notice: "Saved."
    end

    # How tickets can be priced (Pay what you can, Tim 2026-12-19): whether
    # productions and dates may choose Pay what you can, and the amounts
    # buyers choose from unless a production has its own. Switching it off
    # is refused while a production or a date still uses it.
    def update_pricing
      raw = params.require(:ticketing_profile)
      # Benefit tickets (1.6): a nonprofit's only, and saved whatever becomes of Pay what you can below.
      benefit_was = ticketing_profile.benefit_tickets_enabled?
      if raw.key?(:benefit_tickets_enabled) && Current.organization.nonprofit_status.nonprofit?
        ticketing_profile.update!(benefit_tickets_enabled: raw[:benefit_tickets_enabled] == "1")
      end
      if raw[:pwyc_enabled] == "1"
        attrs = { pwyc_enabled: true, pwyc_amounts: PricingOptions.amounts_from(raw[:pwyc_amounts]).presence || PricingOptions::DEFAULT_AMOUNTS,
                  pwyc_another_amount: raw[:pwyc_another_amount] == "1" }
      else
        if (users = PricingOptions.users(Current.organization)).any?
          # Refused, with a window that lists what still uses it.
          flash[:pwyc_in_use] = users
          return redirect_to(section_path("tax"))
        end

        attrs = { pwyc_enabled: false }
      end
      ticketing_profile.update!(attrs)
      notice = if ticketing_profile.pwyc_enabled?
        "Saved. Productions and dates can choose Pay what you can, from #{PricingOptions.for_organization(Current.organization).all_amounts.map { |c| helpers.number_to_currency(c / 100.0).delete_suffix('.00') }.to_sentence}#{', or another amount' if ticketing_profile.pwyc_another_amount?}."
      else
        "Saved. Tickets are priced at a fixed price."
      end
      if ticketing_profile.benefit_tickets_enabled? != benefit_was
        notice += if ticketing_profile.benefit_tickets_enabled?
          " A fixed-price ticket type can say that part of its price is a donation."
        else
          " Benefit tickets are off: ticket types that had a donation part sell as plain tickets from now on."
        end
      end
      redirect_to section_path("tax"), notice: notice
    end

    # Who sees sales: what a production team manager, a production team
    # viewer and the cast see of a production's sales (TicketSalesAccess).
    def update_sharing
      attrs = params.require(:ticketing_profile).permit(:team_manager_sales, :team_viewer_sales, :cast_sales)
      if ticketing_profile.update(attrs)
        redirect_to section_path("sharing"), notice: "Saved. #{ticketing_profile.sharing_words}"
      else
        @section = "sharing"
        flash.now[:alert] = ticketing_profile.errors.full_messages.to_sentence
        render :show, status: :unprocessable_content
      end
    end

    # The box office's comp rules (CompRules): allowed at all, the house
    # limit, what productions may issue, and contracts' own default.
    def update_comps
      raw = params.require(:ticketing_profile).permit(*CompRules::PARAMS)
      if ticketing_profile.update(CompRules.attributes_from(raw, house: true))
        # Requests waiting from a side that may no longer request close (CompRequest).
        CompRequest.close_turned_off!(ticketing_profile.organization)
        words = ticketing_profile.comp_rules_words(names: { team: "productions", contract: "productions on a contract" })
        redirect_to section_path("comps"), notice: "Saved. #{words}"
      else
        @section = "comps"
        flash.now[:alert] = ticketing_profile.errors.full_messages.to_sentence
        render :show, status: :unprocessable_content
      end
    end

    # When a new gift certificate expires, unless it's changed when issuing
    # (1.7): one year after it's issued, or never. On its own page, after
    # Renewals and monthly payments (Tim, 2027-01-01).
    def update_gift_certificates
      expiry = params[:gift_certificate_expiry].presence_in(TicketGiftCertificateIssuing::EXPIRY_CHOICES.keys) || "one_year"
      ticketing_profile.update!(gift_certificate_expiry: expiry)
      redirect_to section_path("gift_certificates"), notice: expiry == "never" ? "Saved. A new gift certificate never expires, unless you set a date when issuing it." : "Saved. A new gift certificate expires one year after it's issued, unless you change the date when issuing it."
    end

    # The box office page (Tim, 2026-10-18): its layout, a welcome line, the
    # address, and a wide image.
    def update_page
      attrs = params.require(:ticketing_profile).permit(:box_office_layout, :welcome_line, :show_address, :wide_image)
      attrs[:welcome_line] = attrs[:welcome_line].to_s.squish.presence if attrs.key?(:welcome_line)
      # Dates under contract with other organizations: the switch, and a tick per show.
      attrs.merge!(Manage::TicketPagesController.contract_dates_attributes(ticketing_profile, params))
      ticketing_profile.wide_image.purge_later if params[:remove_wide_image] == "1" && ticketing_profile.wide_image.attached?
      if ticketing_profile.update(attrs)
        redirect_to section_path("page"), notice: "Landing page saved."
      else
        @section = "page"
        flash.now[:alert] = ticketing_profile.errors.full_messages.to_sentence
        render :show, status: :unprocessable_content
      end
    end

    # The Pages tab's colors (PageColors): the landing page's and every
    # ticket page's, unless a production or a date has its own.
    def update_page_colors
      if ticketing_profile.update(HasPageColors.attributes_from(params[:page_colors]))
        redirect_to section_path("page"), notice: "Page colors saved."
      else
        redirect_to section_path("page"), alert: ticketing_profile.errors.full_messages.to_sentence
      end
    end

    def update
      attrs = params.require(:ticketing_profile)
                    .permit(:slug, :support_email, :default_fee_mode, :price_display, :cash_tax, :default_max_per_order,
                            :reminder_days_before, :attach_pdf_tickets, :enabled, ticketed_event_types: [])
      # Closing a box office (or reopening it from here) is a superadmin's call;
      # managers open theirs with open_box_office.
      # (The Selling tickets switch: a manager can switch a closed one on.)
      opening = attrs[:enabled] == "1" && !ticketing_profile.enabled?
      attrs.delete(:enabled) unless Current.user.superadmin? || opening

      if ticketing_profile.update(attrs)
        if ticketing_profile.saved_change_to_ticketed_event_types?
          relist_dates_by_event_type!
          return redirect_to(section_path("box_office"), notice: event_types_notice)
        end
        # The fees box sits on the Fees and taxes tab and comes back to it.
        back = params[:from].to_s.presence_in(SECTIONS) || "box_office"
        redirect_to section_path(back), notice: { "tax" => "Fees and prices saved.", "notifications" => "Buyer emails saved." }.fetch(back, "Basic info saved.")
      else
        @section = "box_office"
        flash.now[:alert] = ticketing_profile.errors.full_messages.to_sentence
        render :show, status: :unprocessable_content
      end
    end

    def update_tax
      tax = params.fetch(:tax, {}).permit(:name, :percent, :mode, :set_aside)
      rule = TicketTaxSetting.save!(Current.organization, name: tax[:name], percent: tax[:percent], mode: tax[:mode])
      save_set_aside!(tax[:set_aside]) if tax.key?(:set_aside)
      redirect_to section_path("tax"), notice: rule ? "Tax on tickets saved." : "Tickets now carry no tax."
    rescue ArgumentError, ActiveRecord::RecordInvalid => e
      redirect_to section_path("tax"), alert: e.message
    end

    # Gives door access to the staff members ticked, or to one person found by
    # search, at the chosen level. Someone who already has access moves to the
    # new level; managers are skipped (they always have the door).
    def grant_door_access
      level = params[:access_level].presence_in(TicketingAccessGrant::LEVELS)
      return redirect_to(section_path("door"), alert: "Choose what they can do at the door.") unless level

      users = door_candidates
      return redirect_to(section_path("door"), alert: "Choose who can work the door.") if users.empty?

      managers = manager_user_ids
      added = users.reject { |user| managers.include?(user.id) }.count do |user|
        grant = door_grants.find_or_initialize_by(user: user)
        grant.granted_by ||= Current.user
        grant.access_level = level
        grant.save
      end
      notice = if added.zero?
        "They're managers here, so they can already work the door."
      else
        "#{added == 1 ? users.first.person&.name || 'They' : "#{added} people"} can now #{level == 'box_office' ? 'check people in and sell tickets' : 'check people in'} at the door."
      end
      redirect_to section_path("door"), notice: notice
    end

    # Door access for someone not found on CocoScout: they get an emailed
    # invitation, and the grant waits until they accept. Someone who turns out
    # to have an account under that email just gets access.
    def invite_door_access
      level = params[:access_level].presence_in(TicketingAccessGrant::LEVELS) || "check_in"
      email = params[:email].to_s.strip.downcase
      unless email.match?(URI::MailTo::EMAIL_REGEXP)
        redirect_to section_path("door"), alert: "Enter an email address to invite." and return
      end

      if (user = User.find_by(email_address: email))
        grant = door_grants.find_or_initialize_by(user: user)
        grant.granted_by ||= Current.user
        grant.update!(access_level: level)
        redirect_to section_path("door"), notice: "#{user.person&.name || email} can now #{grant.access_description} at the door." and return
      end

      grant = TicketingAccessGrant.invite!(organization: Current.organization, email: email, name: params[:name], level: level, by: Current.user)
      send_door_invitation(grant)
      redirect_to section_path("door"), notice: "Invitation sent to #{email}."
    rescue ActiveRecord::RecordInvalid => e
      redirect_to section_path("door"), alert: e.record.errors.full_messages.to_sentence
    end

    def resend_door_invite
      grant = Current.organization.ticketing_access_grants.pending_invites.find(params[:id])
      send_door_invitation(grant)
      redirect_to section_path("door"), notice: "Invitation sent again to #{grant.invited_email}."
    end

    def update_door_access
      grant = door_grants.find(params[:id])
      level = params[:access_level].presence_in(TicketingAccessGrant::LEVELS)
      grant.update!(access_level: level) if level
      redirect_to section_path("door"), notice: "What they can do while working the door is updated."
    end

    # When the Door shows in the CocoScout app's menu: smart (show days, from
    # the morning or some hours before) or always (DoorTonight).
    def update_door_in_app
      attrs = params.require(:ticketing_profile).permit(:door_in_app, :door_hours_before)
      attrs[:door_hours_before] = attrs[:door_hours_before].presence
      if ticketing_profile.update(attrs)
        redirect_to section_path("door"), notice: "Saved. The app shows Work the door #{ticketing_profile.door_in_app == 'always' ? 'all the time' : 'on show days'}."
      else
        redirect_to section_path("door"), alert: ticketing_profile.errors.full_messages.to_sentence
      end
    end

    # Tap to Pay on iPhone at this organization's door, from its modal on the
    # Door tab: on or off. Switching it on offers it here from then on.
    def update_tap_to_pay
      return redirect_to(section_path("door")) unless TapToPay.offered_to?(Current.organization, Current.user)

      on = params.dig(:ticketing_profile, :tap_to_pay) == "1"
      ticketing_profile.update!(tap_to_pay: on, tap_to_pay_offered: true)
      notice = if !on
        "Tap to Pay on iPhone is off."
      elsif ticketing_profile.enabled?
        "Tap to Pay on iPhone is on. To set up an iPhone, open the CocoScout app and choose Tap to Pay on iPhone in the menu."
      else
        "Tap to Pay on iPhone is on. It starts working once your box office is open."
      end
      redirect_to section_path("door"), notice: notice
    end

    def revoke_door_access
      grant = door_grants.find(params[:id])
      grant.revoke!(by: Current.user)
      redirect_to section_path("door"), notice: grant.pending? ? "Invitation to #{grant.invited_email} withdrawn." : "#{grant.display_name} can no longer work the door."
    end

    private

    # Every room of the locations in use, by location, with its ticketing
    # settings (made as needed). An archived location's rooms aren't here.
    # Ticket sets, grouped by their room (the ones for any room last), how
    # many productions started from each, and the productions whose own
    # ticket types could be saved as one.
    def load_ticket_sets
      sets = Current.organization.ticket_sets.includes(:seat_chart, types: :bundle_of, location_space: { location: :location_spaces }).by_name.to_a
      @set_groups = sets.group_by(&:location_space).sort_by { |room, _| room ? [ 0, room.place_name.downcase ] : [ 1, "" ] }
      @set_uses = ProductionTicketing.where(ticket_set_id: sets.map(&:id)).group(:ticket_set_id).count
      @set_sources = Current.organization.productions.active.joins(production_ticketing: :ticket_tiers)
                            .where(ticket_tiers: { archived_at: nil, put_away: false, pricing: "fixed" }).distinct.order(:name).to_a
    end

    def nothing_to_sell(chart) = "#{chart.name} has no seats or standing room yet. Add them in the designer first."

    def load_rooms
      @locations = Current.organization.locations.active.includes(:location_spaces).order(:name).to_a
      rooms = @locations.flat_map(&:location_spaces)
      settings = RoomTicketingSetting.where(location_space_id: rooms.map(&:id)).index_by(&:location_space_id)
      @room_settings = rooms.to_h { |room| [ room.id, settings[room.id] || RoomTicketingSetting.new(organization: Current.organization, location_space: room) ] }
      # Every room's charts, by room: a chart is listed as soon as it is drawn.
      @room_charts = RoomTicketingSetting.seating_built? ? SeatChart.where(location_space_id: rooms.map(&:id)).order(:name).group_by(&:location_space_id) : {}
      # Where each chart is used: the productions and single dates that
      # chose it for themselves, and the ticket sets saved for it.
      ids = @room_charts.values.flatten.map(&:id)
      @chart_productions = ProductionTicketing.where(seat_chart_id: ids).includes(:production).group_by(&:seat_chart_id).transform_values { |setups| setups.map { |setup| setup.production.name }.sort }
      @chart_dates = TicketListing.where(seat_chart_id: ids).group(:seat_chart_id).count
      @chart_sets = TicketSet.where(seat_chart_id: ids).group(:seat_chart_id).count
      @chart_default_sets = TicketSet.where(id: @room_charts.values.flatten.filter_map(&:default_ticket_set_id)).pluck(:id, :name).to_h
    end

    # On: tax collected from today on is set aside (an organization already
    # on keeps its start date). Off: nothing is set aside.
    def save_set_aside!(value)
      org = Current.organization
      if value == "1"
        org.update_column(:sales_tax_set_aside_since, Date.current) unless org.sales_tax_set_aside_since
      else
        org.update_column(:sales_tax_set_aside_since, nil)
      end
    end

    def door_grants
      Current.organization.ticketing_access_grants.active
    end

    def send_door_invitation(grant)
      AppMailer.with(template_key: "ticketing_door_invitation", to: grant.invited_email, variables: {
        first_name: grant.invited_name.to_s.split.first.presence || "there",
        inviter_name: Current.user.person&.name || Current.user.email_address,
        organization_name: Current.organization.name,
        access_description: grant.access_description,
        accept_url: door_invitation_url(token: grant.invitation_token)
      }).send_template.deliver_later
    end

    def manager_user_ids
      Current.organization.organization_roles.where(company_role: "manager").pluck(:user_id) + [ Current.organization.owner_id ]
    end

    # Staff ticked in the picker (this org's active staff only), or one person
    # chosen from the search — anyone with a CocoScout account.
    def door_candidates
      users = []
      ids = Array(params[:staff_member_ids]).compact_blank
      if ids.any?
        users += Current.organization.organization_staff_members.active.where(id: ids)
                        .includes(person: :user).filter_map { |member| member.person&.user }
      end
      if params[:person_id].present?
        person = Person.where.not(user_id: nil).where(id: params[:person_id]).first
        users << person.user if person
      end
      users.uniq
    end

    def load_door_access
      @door_grants = door_grants.includes(user: :default_person).to_a.sort_by { |grant| grant.display_name.to_s.downcase }
      granted = @door_grants.map(&:user_id)
      managers = manager_user_ids
      # Who the People Picker marks "Has the door": managers always have it.
      @door_taken_person_ids = Person.where(user_id: (granted + managers).compact.uniq).pluck(:id)
      # The organization's managers, named at the top of the list: they can
      # always check people in and sell tickets (Tim, 2026-10-16).
      @door_managers = User.where(id: managers.uniq).includes(:default_person).to_a
                           .map { |user| user.person&.name.presence || user.email_address }.sort_by(&:downcase)
      @door_staff = Current.organization.organization_staff_members.active.includes(person: :user).to_a
                           .reject { |member| member.person&.user_id.in?(granted) || member.person&.user_id.in?(managers) }
                           .sort_by { |member| member.display_name.to_s.downcase }
    end

    def sections
      SECTIONS.map { |key| { key: key, label: SECTION_LABELS.fetch(key), path: section_path(key), group: SECTION_GROUPS[key] } }
    end
    helper_method :sections

    # The box office's event types changed: every production selling by them
    # lists its dates of the kinds added and takes off the ones removed
    # (ProductionTicketingDates, which keeps any date with tickets purchased).
    def relist_dates_by_event_type!
      ProductionTicketing.where(organization_id: Current.organization.id, enabled: true, event_matching: nil)
                         .pluck(:id).each { |id| ProductionTicketingDatesJob.perform_later(id) }
    end

    def event_types_notice
      kinds = EventTypeWords.plural_sentence(ticketing_profile.ticketed_event_types)
      return "Saved. No kind of event goes on sale on its own now, except at a production with event types of its own." if kinds.blank?

      "Saved. At every production that sells tickets on CocoScout and uses your box office's event types, #{kinds} go on sale on their own."
    end

    # What the Donations tab says it saved.
    def donations_notice
      profile = ticketing_profile
      return "Saved. Nobody is requested to donate." unless profile.donations_enabled?

      places = [ ("at checkout" if profile.donations_at_checkout?), ("at the door" if profile.donations_at_door?), ("on your donation page" if profile.donation_page?) ].compact
      places.any? ? "Saved. A donation is requested #{places.to_sentence}." : "Saved. Donations are on, with nowhere chosen to request one yet."
    end

    def section_path(key)
      manage_ticketing_settings_section_path(section: key)
    end

    def set_section
      @section = params[:section].presence || DEFAULT_SECTION
      redirect_to section_path(DEFAULT_SECTION) unless @section.in?(SECTIONS)
    end
  end
end
