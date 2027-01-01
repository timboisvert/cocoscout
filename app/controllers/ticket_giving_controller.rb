# frozen_string_literal: true

# An organization's donation page (/tickets/<org>/give; Tim, 2026-12-08):
# no show and no ticket, for a lobby sign, a program, an email, or the
# organization's website. Its words and amounts are the box office's
# (DonationSettings); an amount opens a checkout of its own
# (TicketDonationPurchasesController). Box office rules apply: the
# organization's ticketing must be on, and its donation page too.
class TicketGivingController < TicketsController
  skip_forgery_protection only: :create

  before_action :set_donation_settings

  def show; end

  def create
    return redirect_to(give_path) if params[:website].present?

    amount = params[:amount].presence || params[:other_amount]
    purchase = Ticketing::Donations.start_page!(organization: @organization, amount_cents: (amount.to_s.delete("$, ").to_f * 100).round)
    Ticketing::MonthlyGiving.start!(purchase) if params[:often] == "monthly" && Ticketing::MonthlyGiving.offered?(@organization)
    redirect_to tickets_donation_purchase_path(token: purchase.token, **embed_params)
  rescue Ticketing::Donations::Error => e
    redirect_to give_path, alert: e.message
  end

  private

  def set_donation_settings
    @settings = DonationSettings.for_organization(@organization)
    raise ActiveRecord::RecordNotFound unless @settings.page?
  end

  def give_path
    tickets_give_path(org: @ticketing_profile.slug, **embed_params)
  end
end
