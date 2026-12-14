# frozen_string_literal: true

module Manage
  # "Ticket packages" (Tim, 2026-12-09: "one single sub
  # page that almost has like a different interface... it's selling things
  # that wrap the tickets"): seasons, multi-show passes, memberships, and
  # group sales in one place, behind one card on Ticketing's home.
  class TicketProgramsController < Manage::TicketingBaseController
    def index
      @page = Ticketing::ProgramsPage.new(Current.organization)
      @q = params[:q].to_s.squish
      @found = @page.search(@q)
      @all = params[:all].presence_in(%w[seasons passes])
    end
  end
end
