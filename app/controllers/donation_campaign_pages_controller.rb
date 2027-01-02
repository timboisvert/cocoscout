# frozen_string_literal: true

# A donation campaign's own page (1.6, Nonprofits): cocoscout.com/d/ and
# the campaign's five characters (ShortKeyService). It is the
# organization's donation page with a goal, a picture, and its own words.
# No sign-in. An amount opens the donation's own checkout
# (TicketDonationPurchasesController), where the fees are chosen and the
# card is taken, as it does from the donation page.
class DonationCampaignPagesController < ApplicationController
  include TicketingEmbeddable

  allow_unauthenticated_access
  skip_forgery_protection only: :create

  rate_limit to: 12, within: 10.minutes, only: :create, name: "donation_campaign_page", with: lambda {
    redirect_to donation_campaign_page_path(code: params[:code]), alert: "Too many tries. Wait a few minutes and try again."
  }

  before_action :set_campaign

  def show
    @settings = DonationSettings.for_organization(@organization)
    @status = @organization.nonprofit_status
  end

  def create
    return redirect_to(page_path) if params[:website].present?

    amount = params[:amount].to_s == "other" ? params[:other_amount] : params[:amount]
    purchase = Ticketing::Donations.start_page!(organization: @organization, campaign: @campaign,
                                                amount_cents: (amount.to_s.delete("$, ").to_f * 100).round,
                                                donor_name: params[:donor_name], donor_email: params[:donor_email])
    Ticketing::MonthlyGiving.start!(purchase) if params[:often] == "monthly" && Ticketing::MonthlyGiving.offered?(@organization)
    redirect_to tickets_donation_purchase_path(token: purchase.token, **embed_params)
  rescue Ticketing::Donations::Error => e
    redirect_to page_path, alert: e.message
  end

  private

  # The campaign at this address, while its organization is a nonprofit
  # with a box office that takes donations.
  def set_campaign
    @campaign = ShortKeyService.find_by_key(type: :campaign, key: params[:code].to_s)
    raise ActiveRecord::RecordNotFound unless @campaign

    @organization = @campaign.organization
    @ticketing_profile = TicketingProfile.for(@organization)
    raise ActiveRecord::RecordNotFound unless @ticketing_profile.enabled? && @organization.nonprofit_status.nonprofit?

    @open = @ticketing_profile.donations_enabled? && @campaign.taking_donations?
    @page_colors = with_embed_colors(PageColors.for(@ticketing_profile, nil, nil))
    use_time_zone_of(@organization)
  end

  def page_path
    donation_campaign_page_path(code: @campaign.short_code, **embed_params)
  end
end
