# frozen_string_literal: true

module Manage
  # "Seasons, memberships, and groups" (Tim, 2026-12-09: "one single sub
  # page that almost has like a different interface... it's selling things
  # that wrap the tickets"): seasons, multi-show passes, memberships, and
  # group sales in one place, behind one card on Ticketing's home.
  class TicketProgramsController < Manage::TicketingBaseController
    def index
      @page = Ticketing::ProgramsPage.new(Current.organization)
      @q = params[:q].to_s.squish
      @found = @page.search(@q)
      @all = params[:all].presence_in(%w[seasons passes groups])
    end

    # "Hold seats for a group" starts from a date: its group form.
    def group
      listing = Current.organization.ticket_listings.find_by(id: params[:listing_id])
      return redirect_to(manage_ticket_programs_path, alert: "Choose the date the group is coming to.") unless listing

      redirect_to manage_new_ticket_listing_group_path(listing)
    end
  end
end
