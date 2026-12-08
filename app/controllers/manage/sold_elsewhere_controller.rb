# frozen_string_literal: true

module Manage
  # What Ticketing opens as until the organization sells its own tickets
  # (the Producer plan, and Pro before it starts; OpenSections), when
  # another organization sells this one's dates under a connected contract
  # (LinkedTicketSales): each such production with how its dates are
  # selling, read-only. Outside the Pro module on purpose (PaidFeatureGate
  # sends the organization here); nothing is set up, sold or refunded from
  # it.
  class SoldElsewhereController < Manage::ManageController
    def index
      @productions = TicketingDashboard.new(Current.organization).sold_elsewhere_productions
      # Its ticket page for dates under contract (ContractTicketPage), which
      # it has even when those dates are sold somewhere other than CocoScout.
      # A course under contract is on that page too, and brings nobody here.
      @ticket_page = ContractTicketPage.tickets?(Current.organization) && !ContractTicketPage.profile!(Current.organization).enabled?
      return redirect_to(manage_path) if @productions.empty? && !@ticket_page

      # Inside the full section, or the section's own page until it is started.
      @started = OpenSections.started?(Current.organization, :ticketing)
    end
  end
end
