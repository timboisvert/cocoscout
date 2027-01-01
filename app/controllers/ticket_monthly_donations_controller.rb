# frozen_string_literal: true

# A monthly donation's own page (/tickets/monthly-donation/<token>): where
# every receipt's "Stop giving monthly" link goes. It says what's given
# each month and stops it from a pink window, with no sign-in: only the
# secret token gets it. Changing the card is on Your account.
class TicketMonthlyDonationsController < ApplicationController
  include TicketingEmbeddable

  allow_unauthenticated_access
  skip_forgery_protection only: :stop

  before_action :set_plan

  def show; end

  def stop
    Ticketing::MonthlyGiving.stop!(@plan)
    redirect_to tickets_monthly_donation_path(token: @plan.token, **embed_params), notice: "Your monthly donation has stopped. You won't be charged again."
  end

  private

  def set_plan
    @plan = TicketPaymentPlan.where(kind: Ticketing::MonthlyGiving::KIND).where.not(status: "pending").find_by!(token: params[:token].to_s)
    @organization = @plan.organization
    @ticketing_profile = TicketingProfile.for(@organization)
    @page_colors = with_embed_colors(PageColors.for(@ticketing_profile, nil, nil))
    use_time_zone_of(@organization)
  end
end
