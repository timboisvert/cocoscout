# frozen_string_literal: true

module Manage
  # What phones did on one date while working the door with no connection
  # (TicketDoorAction): everything they sent once they were back, and first
  # what did not add up (a ticket checked in twice, a refunded ticket let
  # in, a code that is no ticket, comps past the limit or the seats left),
  # each until someone marks it looked at. Reached from the date's page.
  class TicketDoorActionsController < Manage::TicketingBaseController
    before_action :set_listing

    def index
      actions = @listing.door_actions.includes(:ticket_order, :ticket_order_item, { ticket: :ticket_tier }, { user: :default_person }, { looked_by: :default_person })
      @to_look_at = actions.to_look_at.in_order.to_a
      @looked_at = actions.where(needs_look: true).where.not(looked_at: nil).order(looked_at: :desc).to_a
      @total = @listing.door_actions.count
      @sent = actions.order(acted_at: :desc, id: :desc).limit(SHOWN).to_a
    end
    SHOWN = 300

    def looked_at
      action = @listing.door_actions.to_look_at.find(params[:action_id])
      action.update!(looked_at: Time.current, looked_by: Current.user)
      redirect_to manage_ticket_listing_door_actions_path(@listing), notice: "Marked as looked at."
    end

    def looked_at_all
      count = @listing.door_actions.to_look_at.update_all(looked_at: Time.current, looked_by_id: Current.user.id, updated_at: Time.current)
      redirect_to manage_ticket_listing_door_actions_path(@listing), notice: count.positive? ? "Marked #{helpers.pluralize(count, 'action')} as looked at." : "Nothing was waiting to be looked at."
    end

    private

    def set_listing
      @listing = Current.organization.ticket_listings.includes(:production, show: :location).find(params[:id])
    end
  end
end
