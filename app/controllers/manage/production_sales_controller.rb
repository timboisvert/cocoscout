# frozen_string_literal: true

module Manage
  # A production's ticket sales for its production team, in the Production
  # Dashboard (TicketSalesAccess levels, set in Ticketing settings → Who sees
  # sales): how each date is selling, one date's numbers and who's coming,
  # and comps within the team's allowance (Ticketing settings → Comps).
  # Deliberately not under /manage/ticketing and not in PaidFeatureGate's
  # FEATURE_BY_CONTROLLER: the Ticketing module stays the organization's
  # managers' (they're sent to it from here); this is the view a team gets by
  # role, gated here on Pro and an open box office.
  class ProductionSalesController < Manage::ManageController
    include GivesComps
    include RequestsComps

    before_action :set_production
    before_action :check_production_access
    before_action :require_sales_level!
    before_action :set_listing, only: %i[show create_comp preview_comps update_comp remove_comp request_comps withdraw_comp_request]

    def index
      @filter = params[:dates] == "past" ? "past" : "upcoming"
      scope = live_listings.includes(:ticket_tiers, show: %i[location location_space])
      @listings = if @filter == "past"
        scope.where("shows.date_and_time < ?", Time.current).order("shows.date_and_time DESC").limit(100).to_a
      else
        scope.where("shows.date_and_time >= ?", Time.current).order("shows.date_and_time").to_a
      end
      @stats = Ticketing::ListingStats.for(@listings)
      # The link buyers use: this production's own, or the seller's page for
      # the production these dates belong to.
      @link_url = short_link_url(code: ShortLink.canonical_for!(@sold_elsewhere ? (@listings.first&.production || @production) : @production).code)
      # What the seller's checkout box brought (Newsletters, step 1): a small
      # line, and nothing until somebody has ticked the box.
      @follow_words = ContractMailingLists.follow_words(@sharing_contracts) if @sold_elsewhere
      # ...and what its own ticket page sold (ContractTicketPage), over every
      # date of the production, not only the ones this filter lists.
      @sold_from_page_words = ContractTicketPage.sold_words(Current.organization, live_listings.pluck(:id)) if @sold_elsewhere
    end

    def show
      @stats = Ticketing::ListingStats.of(@listing)
      @link = TicketLink.for(@listing.show, listing: @listing)
      return unless @level == :full

      @guest_orders = @listing.ticket_orders.where(status: TicketOrder::WAS_PAID).includes(:ticket_order_items, tickets: %i[ticket_tier ticket_pass bundle_tier])
                              .order(:buyer_name, :id).to_a.select { |o| o.tickets.any? { |t| Ticket::SOLD_STATUSES.include?(t.status) } }
      @allowance = TicketSalesAccess.comp_allowance(Current.user, @listing)
      @comp_request = comp_request_for(@listing) if @allowance
      @changeable_comp_ids = TicketComps.changeable_ids(@listing, Current.user)
    end

    # A comp from a production team manager, within their allowance; the
    # same form as the manager's (GivesComps).
    def create_comp
      give_comp_within_allowance(@listing, TicketSalesAccess.comp_allowance(Current.user, @listing), back: sale_path)
    end

    # A comp their side issued, corrected or taken back (GivesComps).
    # Only at the full view, where comps are given.
    def update_comp
      return redirect_to(sale_path, alert: "You can't change comps for this date.") unless @level == :full

      change_comp_given(@listing, back: sale_path)
    end

    def remove_comp
      return redirect_to(sale_path, alert: "You can't change comps for this date.") unless @level == :full

      remove_comp_given(@listing, back: sale_path)
    end

    # More comps for this date, requested from the organization
    # (RequestsComps). Only at the full view, where comps are issued.
    def request_comps
      return redirect_to(sale_path, alert: "You can't request comps for this date.") unless @level == :full

      request_comps_for(@listing, back: manage_production_sale_path(@production, @listing, anchor: "comps"))
    end

    def withdraw_comp_request
      return redirect_to(sale_path, alert: "You can't request comps for this date.") unless @level == :full

      withdraw_comp_request_for(@listing, back: manage_production_sale_path(@production, @listing, anchor: "comps"))
    end

    # A pasted list's preview, within the same allowance.
    def preview_comps
      preview_comps_within_allowance(@listing, TicketSalesAccess.comp_allowance(Current.user, @listing))
    end

    private

    # Scoped to the current org: a bare find here would reach another org's production.
    def set_production
      @production = Current.organization.productions.find(params[:production_id])
    end

    # This production's own dates on sale. When its dates follow another
    # organization's contract (LinkedDates), the tickets are that
    # organization's: its listings for those dates, read through the link
    # and nothing else of theirs (LinkedTicketSales).
    def live_listings
      return LinkedTicketSales.listings_for_production(@production) if @sold_elsewhere

      Current.organization.ticket_listings.where(production: @production).where.not(status: %w[draft canceled])
             .joins(:show).where(shows: { canceled: false })
    end

    def set_listing
      @listing = live_listings.includes(:production, show: :location).find(params[:id])
    end

    def sale_path
      manage_production_sale_path(@production, @listing, anchor: "guests")
    end

    # What this user sees by role (TicketSalesAccess): Pro, box office open,
    # and a production team manager or viewer whom Who sees sales lets in.
    # The organization's managers have the whole module, so they go there.
    def require_sales_level!
      # Dates that follow another organization's contract: that organization
      # sells the tickets, and this page is the window onto them, for this
      # organization's managers too (they have no Ticketing for these dates).
      sharing = LinkedTicketSales.connections_for_production(@production).select { |connection| LinkedTicketSales.sharing?(connection) }
      @sharing_contracts = sharing.map(&:contract)
      @seller = sharing.first&.organization
      if @seller
        @sold_elsewhere = true
        @level = LinkedTicketSales.production_level(Current.user, @production)
        return if @level

        return redirect_to(manage_production_path(@production), notice: "Ticket sales for #{@production.name} aren't shared with you.")
      end

      # Connected, but the seller has stopped sharing its sales: say so,
      # and never send anyone on to set up a box office for dates that
      # another organization sells.
      unshared = LinkedTicketSales.connections_for_production(@production).first&.organization
      if unshared && @production.tickets_mode != "cocoscout"
        return redirect_to(manage_production_path(@production),
                           notice: "#{unshared.name} sells the tickets for these dates, and isn't sharing its ticket sales for this contract right now.")
      end

      if Current.user.superadmin? || Current.organization.manageable_by?(Current.user) ||
         OrganizationAccess.role_gives?(Current.user, Current.organization, :ticketing)
        return redirect_to(manage_production_ticketing_path(@production))
      end

      @level = TicketSalesAccess.team_level_for(Current.user, @production)
      return if @level

      redirect_to manage_production_path(@production), notice: "Ticket sales for #{@production.name} aren't shared with you."
    end
  end
end
