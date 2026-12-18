# frozen_string_literal: true

module Manage
  # The answer to "Schedule the bartender in Staffing?" (StaffingOffer):
  # move the role to Staffing, or keep casting it and never be asked again.
  class StaffingOffersController < Manage::ManageController
    before_action :ensure_owner_or_manager_only

    def update
      offers = StaffingOffer.new(Current.organization)
      offer = offers.offer(params[:id])
      return redirect_to(manage_casting_path, alert: "That role is no longer offered for Staffing.") unless offer

      if params[:choice] == "move"
        moved = offers.move!(offer.key)
        words = moved.shifts.zero? ? "It has no coming dates with anyone cast, so there are no shifts yet." : "#{moved.shifts} #{moved.shifts == 1 ? 'shift is' : 'shifts are'} on the schedule, and nobody has been notified. Publish the week when you are ready."
        redirect_to manage_staffing_scheduling_path(week_start: (moved.first_date || Time.current).to_date.beginning_of_week.iso8601), notice: "#{offer.name} is in Staffing now. #{words}"
      else
        offers.keep!(offer.key)
        redirect_to manage_casting_path, notice: "#{offer.name} stays in casting. We won’t bring this up again."
      end
    end
  end
end
