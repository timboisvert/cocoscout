# frozen_string_literal: true

# The Follow box on an organization's ticket page (TicketPageFollow;
# Newsletters, step 2). No sign-in. The sign-up form's guards: a hidden trap
# field, and a limit on tries.
class TicketPageFollowsController < ApplicationController
  include TicketingEmbeddable

  allow_unauthenticated_access
  # On an organization's own website the page sits in a frame, where the
  # session's cookie may not travel (as with starting a checkout).
  skip_forgery_protection only: :create
  layout "storefront"

  rate_limit to: 8, within: 10.minutes, only: :create, name: "ticket_page_follow", with: lambda {
    redirect_to tickets_box_office_path(org: params[:org], anchor: "follow"), alert: "Too many tries. Wait a few minutes and try again."
  }

  # The address went in. The page answers the same way whatever happens to
  # it, so it never says whether an address is on a list.
  def create
    profile, = TicketingProfile.at_address(params[:org])
    raise ActiveRecord::RecordNotFound unless profile && page_open?(profile)

    back = { org: profile.slug, **embed_params }
    # From a show's own page (no dates on sale), the answer is on that page.
    @event = params[:event].to_s if params[:event].to_s.match?(/\A[\w-]{1,120}\z/)
    # A filled-in trap field (tickets/_bot_trap): nothing is sent, and the page says the same.
    if params[:website].present?
      Rails.logger.warn("[TicketPageFollows] honeypot tripped ip=#{request.remote_ip}")
      return redirect_to(page_path(**back, follow: "sent", anchor: "follow"), status: :see_other)
    end

    unless TicketPageFollow.request!(profile, params[:email], urls: self)
      return redirect_to(page_path(**back, anchor: "follow"), alert: "Enter an email address to follow #{profile.organization.name}.", status: :see_other)
    end

    flash[:follow_email] = params[:email].to_s.strip.downcase
    redirect_to page_path(**back, follow: "sent", anchor: "follow"), status: :see_other
  end

  # The link in the email.
  def show
    @organization, @email = TicketPageFollow.read(params[:token])
    profile = @organization&.ticketing_profile
    @ticketing_profile = profile if profile && page_open?(profile)
    @page_path = @ticketing_profile && tickets_box_office_path(org: @ticketing_profile.slug)
    @storefront_organization = @organization
    @storefront_sold_line = ""
    @storefront_brand = "Sent with CocoScout"
    @storefront_no_header = true
    @page_colors = PageColors.for(@ticketing_profile) if @ticketing_profile
    return unless @organization

    follower = TicketPageFollow.confirm!(@organization, @email)
    @followed = follower&.subscribed? == true && !EmailSuppression.suppressed?(@email)
  end

  private

  # The page is there for the public: a box office that is open, or the
  # page an organization has for its dates under contract.
  def page_path(**back)
    @event ? tickets_event_path(event: @event, **back) : tickets_box_office_path(**back)
  end

  def page_open?(profile)
    profile.enabled? || ContractTicketPage.page?(profile.organization)
  end
end
