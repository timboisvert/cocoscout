# frozen_string_literal: true

module Manage
  # A new person's first setup (FirstSetup), from "What brings you to
  # CocoScout?" to their first show on sale: who they are, their venue or
  # organization, their first show, its tickets, and their ticket page, where
  # Pro is explained and started. Each step saves, and "I'll do this later"
  # keeps what's there. Anyone already on a team uses the normal pages, unless
  # they chose "Create an organization": the same screens with `new` in the
  # address until the organization is made, and its own setup after that.
  class ProducerSetupController < Manage::ManageController
    include Manage::ProCheckout

    before_action :load_setup
    before_action :ensure_first_run
    before_action :work_in_its_organization
    before_action :hide_sidebar
    before_action :earlier_steps_first, only: %i[organization save_organization first_show save_first_show tickets save_tickets price ticket_page put_on_sale]

    # Where they are: the first step that isn't done.
    def show
      remember_how_they_came
      redirect_to step_path(@setup.next_step)
    end

    def who; end

    def save_who
      return leave_for_my if params[:kind] == "performer" && !@another

      unless params[:kind].in?(FirstSetup::KINDS)
        @errors = { "kind" => "Choose one to continue." }
        return render :who, status: :unprocessable_content
      end
      # A producer turned venue still has the venue to choose.
      @setup.update!(kind: params[:kind], answers: @setup.answers.merge("another" => @another, "contract_id" => @contract_id).compact)
      redirect_to manage_producer_setup_organization_path(draft_params)
    end

    def organization
      @venue = SetupVenue.of(@setup.location)
      @name = @setup.organization&.name
      @time_zone = @setup.organization&.time_zone
      @nonprofit = @setup.organization ? @setup.organization.nonprofit : lead_says_nonprofit?
    end

    def save_organization
      @venue = chosen_venue if @setup.venue?
      @name = params[:name].to_s.strip
      @time_zone = params[:time_zone].to_s
      @time_zone = TimeZones.named_for(@time_zone) if @time_zone.include?("/")
      @nonprofit = params[:nonprofit] == "yes"
      @setup.save_organization!(name: @name, venue: @venue, time_zone: @time_zone, nonprofit: (@nonprofit if params[:nonprofit].present?))
      # "I only have one show, so use its name": the show's name is entered too.
      if params[:show_name_too] == "1" && @setup.production.nil?
        @setup.update!(answers: @setup.answers.merge("show" => @setup.answer(:show).merge("name" => @name)))
      end
      ensure_person_in_organization!(@setup.organization)
      make_current(@setup.organization)
      if @contract_id
        @setup.finish! if @setup.open?
        return redirect_to(my_connect_contract_path(@contract_id), notice: "#{@setup.organization.name} is ready.")
      end
      redirect_to manage_producer_setup_first_show_path
    rescue FirstSetup::Invalid => e
      again :organization, e
    end

    # The venue they chose or entered, as the page shows it: its address and
    # its time zone. Nothing is saved.
    def venue
      chosen = chosen_venue
      return render(json: { errors: { base: "That venue couldn't be used. Please choose another, or add it." } }, status: :unprocessable_content) unless chosen

      render json: chosen
    end

    def first_show
      @venue = SetupVenue.of(@setup.location)
      @details = { "name" => @setup.production&.name || @setup.answer(:show)["name"] }.compact.reverse_merge(@setup.answer(:show))
    end

    def save_first_show
      @details = params.fetch(:show, {}).permit(:name, :genre, :repeats, :first_date, :last_date, :time, :duration).to_h
      @venue = @setup.venue? ? SetupVenue.of(@setup.location) : chosen_venue
      @setup.save_show!(@details, venue: @venue)
      make_current(@setup.organization, @setup.production)
      redirect_to @setup.tickets_ready? ? manage_producer_setup_ticket_page_path : manage_producer_setup_tickets_path
    rescue FirstSetup::Invalid => e
      again :first_show, e
    end

    def tickets
      setup = @setup.production.production_ticketing
      @mode = @setup.production.tickets_mode.presence_in(%w[cocoscout elsewhere none]) || "cocoscout"
      @url = @setup.production.tickets_url
      @fee_mode = setup&.fee_mode || "buyer"
      @tiers = @setup.tiers.map { |tier| { "name" => tier.name, "price" => format("%.2f", tier.price_cents / 100.0), "seats" => tier.quantity } }
    end

    def save_tickets
      sent = params.fetch(:tickets, {}).permit(:mode, :url, :fee_mode, tiers: {}).to_h
      @mode = sent["mode"].presence_in(%w[cocoscout elsewhere none]) || "cocoscout"
      @url = sent["url"].to_s.strip
      @fee_mode = sent["fee_mode"].presence_in(TicketingProfile::FEE_MODES) || "buyer"
      @tiers = sent["tiers"].to_h.values.map { |row| row.to_h.slice("name", "price", "seats") }
      @setup.save_tickets!(mode: @mode, url: @url, tiers: @tiers, fee_mode: @fee_mode)
      return redirect_to(manage_producer_setup_ticket_page_path) if @mode == "cocoscout"

      finish_without_selling
    rescue FirstSetup::Invalid => e
      again :tickets, e
    end

    # What a buyer pays for a price, while it's being entered.
    def price
      cents = (BigDecimal(params[:price].to_s.delete("$, "), exception: false).to_d * 100).round.to_i
      return head(:unprocessable_content) unless cents.between?(0, 10_000_000)

      quote = TicketPricing.quote(items: [ { price_cents: cents } ], fee_mode: params[:fee_mode].presence_in(TicketingProfile::FEE_MODES) || "buyer")
      render json: { pays: helpers.ticket_price(quote.total_cents), receives: helpers.ticket_price(quote.org_net_cents), free: cents.zero? }
    end

    # Back from the payment page without paying, nothing goes on sale later
    # when Pro starts for some other reason.
    def ticket_page
      @setup.update!(sale_requested_at: nil) if @setup.sale_requested_at && params[:payment] == "left"
      @left_payment = params[:payment] == "left"
      @interval = @setup.answer(:plan)["interval"].presence_in(SignupTracking::PLAN_INTERVALS) || "month"
      @listing = @setup.first_listing
      @pro = @setup.organization.feature_available?(:ticketing)
      @bill = FirstSetup.first_bill
      @also_on_pro = @pro || !@another ? [] : other_organizations_on_pro
      return unless @listing.nil?

      redirect_to manage_producer_setup_first_show_path, alert: "Every date of this show has passed. Choose new dates."
    end

    def put_on_sale
      @organization = @setup.organization
      return redirect_to(manage_producer_setup_ticket_page_path) if @setup.first_listing.nil?

      if @organization.feature_available?(:ticketing)
        @setup.put_on_sale!
        return redirect_to(manage_producer_setup_on_sale_path)
      end

      interval = params[:interval].presence_in(SignupTracking::PLAN_INTERVALS) || "month"
      @setup.update!(sale_requested_at: Time.current, answers: @setup.answers.merge("plan" => { "interval" => interval }))
      start_checkout(interval, back_to: manage_producer_setup_ticket_page_url(payment: "left"))
    rescue TicketsAnswer::Error => e
      redirect_to manage_producer_setup_ticket_page_path, alert: e.message
    end

    def on_sale
      return redirect_to(manage_producer_setup_path) unless @setup.on_sale?

      @production = @setup.production
      @profile = TicketingProfile.for(@setup.organization)
      @link = short_link_url(code: ShortLink.canonical_for!(@production).code)
    end

    # Everything entered so far stays. With tickets still to finish, the show
    # waits on Ticketing's own list; with no organization yet, back to My.
    def later
      return cancel if @setup.organization.nil?

      Current.user.activate_guide!(:production_next_steps) if @setup.production
      return redirect_to(manage_ticketing_path) if @setup.tickets_ready?

      redirect_to_intent_or(manage_path, notice: "#{@setup.organization.name} is ready. Finish the rest whenever you like.")
    end

    # The X on Home's reminder: it's gone for good, and the rest stays.
    def close_reminder
      @setup.update!(reminder_closed_at: Time.current)
      redirect_to manage_path, status: :see_other
    end

    private

    # Someone who came by a lead's link, when CocoScout's own notes say the
    # lead is a nonprofit: the question starts on Yes.
    def lead_says_nonprofit?
      Lead.where(signed_up_user_id: Current.user.id, nonprofit: true).exists?
    end

    def load_setup
      @setup = params[:new].present? ? FirstSetup.draft_for(Current.user) : FirstSetup.for(Current.user, organization: Current.organization)
      @another = @setup.organization ? @setup.another? : Current.user.accessible_organizations.any?
      # On the first screen it comes from the address; from then on it's saved.
      asked = action_name.in?(%w[show who save_who]) && @setup.organization.nil?
      @contract_id = asked ? params[:contract].presence&.to_i : @setup.contract_id
    end

    # What keeps these pages on the organization being made.
    def draft_params
      params[:new].present? && @setup.organization.nil? ? { new: 1, contract: @contract_id }.compact : {}
    end
    helper_method :draft_params

    # For someone with no organization, or on their way through this one. Its
    # last screen stays open once it's done.
    def ensure_first_run
      return if Current.user.accessible_organizations.none?
      return if params[:new].present? && @setup.organization.nil?

      organization = @setup.organization
      mine = organization && Current.user.accessible_organizations.exists?(id: organization.id) && organization.manageable_by?(Current.user)
      return if mine && (action_name == "on_sale" ? @setup.on_sale? : @setup.open?)

      # Already on sale, and they pressed Back to it.
      redirect_to(mine && @setup.on_sale? ? manage_ticketing_path : manage_path)
    end

    def work_in_its_organization
      return unless @setup.organization

      make_current(@setup.organization, @setup.production) unless Current.organization == @setup.organization
      use_time_zone_of(@setup.organization)
    end

    def earlier_steps_first
      needs = { "organization" => @setup.kind, "save_organization" => @setup.kind, "first_show" => @setup.organization, "save_first_show" => @setup.organization,
                "tickets" => @setup.production, "save_tickets" => @setup.production, "price" => @setup.production }
      ready = needs.key?(action_name) ? needs[action_name].present? : @setup.tickets_ready?
      redirect_to step_path(@setup.next_step) unless ready
    end

    def step_path(step)
      case step
      when :who then manage_producer_setup_who_path(draft_params)
      when :organization then manage_producer_setup_organization_path(draft_params)
      when :show then manage_producer_setup_first_show_path
      when :tickets then manage_producer_setup_tickets_path
      else manage_producer_setup_ticket_page_path
      end
    end

    # From a button about producing, "I perform" isn't one of the answers;
    # from a Pro button, the plan it named is the one chosen at the end.
    def remember_how_they_came
      came = {}
      came["producing"] = true if params[:from] == "producer"
      if SignupTracking::SIGNUP_PLANS.include?(params[:plan].to_s)
        came["plan"] = { "interval" => params[:interval].to_s.presence_in(SignupTracking::PLAN_INTERVALS) || "year", "named" => true }
      end
      @setup.update!(answers: @setup.answers.merge(came)) if came.any?
    end

    # The venue from the form, or the one already saved.
    def chosen_venue
      place = params[:place].present? ? params.expect(place: Venue::PLACE_FIELDS.map(&:to_sym) + [ :private_home ]).to_h : nil
      SetupVenue.from(venue_id: params[:venue_id], place: place, current: @setup.location)
    end

    def again(step, problem)
      @errors = problem.errors
      render step, status: :unprocessable_content
    end

    # Sold somewhere else, or no tickets: there's nothing to put on sale. A
    # Pro button brought them here for Pro, so that comes next.
    def finish_without_selling
      @setup.finish!
      Current.user.activate_guide!(:production_next_steps)
      plan = @setup.answer(:plan)
      if plan["named"] && !@setup.organization.on_paid_plan?
        session[:return_to_home_after_checkout] = true
        return redirect_to(manage_billing_path(upgrade: plan["interval"]))
      end
      redirect_to_intent_or(manage_path, notice: "#{@setup.production.name} is ready!")
    end

    # Out of a setup with nothing made: back to where they came from.
    def cancel
      return leave_for_my unless @another || @contract_id

      @setup.destroy! if @setup.persisted?
      redirect_to @contract_id ? my_connect_contract_path(@contract_id) : manage_path
    end

    def other_organizations_on_pro
      theirs = Organization.where(owner: Current.user).or(Organization.where(id: Current.user.organization_roles.where(company_role: "manager").select(:organization_id)))
      theirs.where.not(id: @setup.organization_id).order(:name).select(&:on_paid_plan?)
    end

    # Not manage_path: with no organization that goes through the
    # organization picker straight back here.
    def leave_for_my
      @setup.destroy! if @setup.persisted? && @setup.organization.nil?
      remember_my_dashboard
      redirect_to my_dashboard_path
    end

    def make_current(organization, production = nil)
      user = Current.user.id.to_s
      session[:current_organization_id] = {} unless session[:current_organization_id].is_a?(Hash)
      session[:current_organization_id][user] = organization.id
      Current.organization = organization
      return unless production

      session[:current_production_id_for_organization] = {} unless session[:current_production_id_for_organization].is_a?(Hash)
      session[:current_production_id_for_organization]["#{user}_#{organization.id}"] = production.id
    end

    def hide_sidebar
      @show_manage_sidebar = false
    end

    # So the next sign-in lands on My too.
    def remember_my_dashboard
      prefs = cookies.encrypted[:last_dashboard]
      prefs = {} unless prefs.is_a?(Hash)
      prefs[Current.user.id.to_s] = "my"
      cookies.encrypted[:last_dashboard] = { value: prefs, expires: 1.year.from_now }
    end
  end
end
