# frozen_string_literal: true

module Manage
  # Donation campaigns (1.6, Nonprofits): the list, a campaign's own page
  # (what it raised, where from, and its donations), the window that adds
  # or changes one, the three switches for where it is requested, and
  # ending it. A nonprofit's only (NonprofitStatus).
  class DonationCampaignsController < Manage::TicketingBaseController
    include NonprofitDonations

    before_action :require_change!, except: %i[index show]
    before_action :set_campaign, except: %i[index create]

    def index
      @campaigns = Current.organization.donation_campaigns.newest.includes(:fund).with_attached_picture.to_a
    end

    def show
      given = @campaign.given
      by_channel = given.group(:channel).sum(:total_cents)
      sum = ->(channels) { by_channel.slice(*channels).values.sum }
      @by_place = [
        [ "At checkout", sum.call(%w[checkout]) ],
        [ "On its page", sum.call(%w[page]) ],
        [ "While working the door", sum.call(%w[door_card door_tap door_cash]) ],
        [ "Recorded: checks and grants", sum.call(TicketDonation::RECORDED.keys) ]
      ]
      @pagy, @donations = pagy(@campaign.ticket_donations.was_given.newest.includes(:production, :ticket_listing, :ticket_order), limit: 25)
      @url = donation_campaign_page_url(code: @campaign.short_code!)
    end

    def create
      campaign = Current.organization.donation_campaigns.new(campaign_params)
      campaign.transaction do
        campaign.fund = fund_for(campaign) if campaign.valid?
        campaign.save!
        campaign.short_code!
        @took_over = campaign.request_only_here!
      end
      redirect_to manage_donation_campaign_path(campaign), notice: "#{campaign.name} is running.#{took_over_words}"
    rescue ActiveRecord::RecordInvalid => e
      redirect_to manage_donation_campaigns_path, alert: "#{e.record.errors.full_messages.to_sentence}. Nothing was saved."
    end

    def update
      @campaign.assign_attributes(campaign_params)
      @campaign.fund = fund_for(@campaign) if params.dig(:campaign, :fund_choice)
      if @campaign.save
        redirect_to manage_donation_campaign_path(@campaign), notice: "#{@campaign.name} was saved."
      else
        redirect_to manage_donation_campaign_path(@campaign), alert: "#{@campaign.errors.full_messages.to_sentence}. Nothing was saved."
      end
    end

    # One of the three switches under "Where it's requested".
    def where
      key = params[:place].to_s.presence_in(DonationCampaign::WHERE.keys.map(&:to_s))
      return redirect_to(manage_donation_campaign_path(@campaign), alert: "Choose where it is requested.") unless key

      on = params[:on] == "1"
      @campaign.update!(key => on)
      @took_over = on ? @campaign.request_only_here! : []
      words = DonationCampaign::WHERE.fetch(key.to_sym).sub(/\A./, &:downcase)
      redirect_to manage_donation_campaign_path(@campaign),
                  notice: (on ? "Donations given #{words} go to #{@campaign.name}.#{took_over_words}" : "Donations given #{words} no longer go to #{@campaign.name}.")
    end

    def finish
      @campaign.update!(ended_at: Time.current)
      redirect_to manage_donation_campaign_path(@campaign), notice: "#{@campaign.name} has ended. Its page says so, and what it raised stays in its fund."
    end

    def reopen
      @campaign.update!(ended_at: nil, ends_on: (@campaign.ends_on if @campaign.ends_on && @campaign.ends_on >= @campaign.today))
      redirect_to manage_donation_campaign_path(@campaign), notice: "#{@campaign.name} is running again."
    end

    # Only a campaign nothing was given to; one with donations is ended.
    def destroy
      if @campaign.ticket_donations.exists?
        redirect_to manage_donation_campaign_path(@campaign), alert: "#{@campaign.name} has donations, so it can be ended but not removed."
      else
        @campaign.destroy!
        redirect_to manage_donation_campaigns_path, notice: "#{@campaign.name} was removed."
      end
    end

    private

    def set_campaign
      @campaign = Current.organization.donation_campaigns.find(params[:id])
    end

    def campaign_params
      params.require(:campaign).permit(:name, :purpose, :story, :goal, :starts_on, :ends_on, :progress, :closes_at_goal, :picture)
    end

    # The fund its donations are kept in: one of its own, made with the
    # campaign's name and restricted by donors; General; or a fund there is.
    def fund_for(campaign)
      choice = params.dig(:campaign, :fund_choice).to_s
      case choice
      when "general" then nil
      when "own", ""
        return campaign.fund if campaign.fund && choice.blank?

        Current.organization.funds.find_by("lower(name) = ?", campaign.name.downcase) ||
          Current.organization.funds.create!(name: campaign.name, kind: "donor", description: "From the campaign of the same name")
      else Current.organization.funds.find(choice)
      end
    end

    def took_over_words
      names = Array(@took_over)
      names.any? ? " It takes over from #{names.to_sentence} there: one campaign is requested in a place at a time." : ""
    end
  end
end
