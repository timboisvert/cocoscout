# frozen_string_literal: true

module Manage
  # Donations in Ticketing (Tim, 2026-12-08): the Donations page (what was
  # given in a period, the list, and its download: DonationsReport); from an
  # order's page or the list, sending a donation's receipt again and
  # refunding it (Ticketing::Donations); and the donation page's code as a
  # sign to print.
  class TicketDonationsController < Manage::TicketingBaseController
    before_action :set_donation, only: %i[resend refund remove]
    before_action :require_nonprofit_for_recording, only: %i[record remove]

    def index
      @report = DonationsReport.new(Current.organization, period: params[:period], production: params[:production], how: params[:how])
      @settings = DonationSettings.for_organization(Current.organization)
      respond_to do |format|
        format.html do
          @pagy, @donations = pagy(@report.donations, limit: 50)
          # "with 2 tickets" beside a donation given with an order, in one query.
          @ticket_counts = Ticket.where(ticket_order_id: @donations.filter_map(&:ticket_order_id), status: Ticket::SOLD_STATUSES).group(:ticket_order_id).count
        end
        format.csv { send_data @report.to_csv, filename: @report.filename, type: "text/csv" }
      end
    end

    # The donation page's code on a sheet of its own, for a lobby or a table.
    def sign
      @settings = DonationSettings.for_organization(Current.organization)
      return redirect_to(manage_ticketing_settings_section_path(section: "donations"), alert: "Switch on your donation page first.") unless @settings.page?

      @url = tickets_give_url(org: ticketing_profile.slug)
      render layout: "print"
    end

    # The thank-you again, by itself, to the address on the donation.
    def resend
      if @donation.donor_email.present? && @donation.was_given?
        TicketDonationMailer.thank_you(@donation).deliver_later
        @donation.update_columns(receipt_sent_at: Time.current)
        redirect_to back_path, notice: "The receipt was sent again to #{@donation.donor_email}."
      else
        redirect_to back_path, alert: "This donation has no email address to send to."
      end
    end

    # All of it goes back to whoever gave it.
    def refund
      Ticketing::Donations.refund!(@donation, by: Current.user)
      redirect_to back_path, notice: "#{helpers.number_to_currency(@donation.refunded_cents / 100.0)} was refunded to #{@donation.donor_words}."
    rescue Ticketing::Donations::Error => e
      redirect_to back_path, alert: e.message
    end

    # A donation that came another way, recorded by hand (1.6): a check,
    # cash, a bank transfer, a grant, or goods and services.
    def record
      raw = params.fetch(:donation, {})
      donation = Ticketing::Donations.record!(
        organization: Current.organization, how: raw[:how], by: Current.user,
        amount_cents: (raw[:amount].to_s.delete("$, ").to_d * 100).to_i,
        donor_name: raw[:donor_name], donor_email: raw[:donor_email], received_on: raw[:received_on],
        check_number: raw[:check_number], description: raw[:description],
        purpose: purpose_from(raw[:purpose]), thank_you: raw[:thank_you] == "1"
      )
      amount = donation.in_kind? && donation.total_cents.zero? ? donation.description : helpers.number_to_currency(donation.total_cents / 100.0)
      sent = donation.receipt_sent_at ? " A thank-you is on its way to #{donation.donor_email}." : ""
      redirect_to recorded_return_path, notice: "Recorded: #{amount} from #{donation.donor_words}, for #{donation.donation_campaign&.name || donation.fund&.name || Fund::GENERAL}.#{sent}"
    rescue Ticketing::Donations::Error, ActiveRecord::RecordNotFound => e
      redirect_to recorded_return_path, alert: (e.is_a?(ActiveRecord::RecordNotFound) ? "That campaign or fund is not one of yours. Nothing was recorded." : "#{e.message} Nothing was recorded.")
    end

    # A recorded donation taken back off: its entry in Books is reversed.
    def remove
      Ticketing::Donations.remove_recorded!(@donation)
      redirect_to recorded_return_path, notice: "Removed. #{@donation.donor_words}'s donation is off the list, and its entry in Books was reversed."
    rescue Ticketing::Donations::Error => e
      redirect_to recorded_return_path, alert: e.message
    end

    private

    def require_nonprofit_for_recording
      return redirect_to(manage_ticket_donations_path, alert: "Recording a donation is for a nonprofit. Organization settings, under Nonprofit, is where that is answered.") unless Current.organization.nonprofit_status.nonprofit?

      return if OrganizationAccess.allows?(Current.user, Current.organization, :ticketing, :manage)

      redirect_to(manage_ticket_donations_path, alert: "You can look at donations but not change them.")
    end

    # "campaign_12", "fund_3", or nothing for General.
    def purpose_from(raw)
      kind, id = raw.to_s.split("_", 2)
      case kind
      when "campaign" then Current.organization.donation_campaigns.find(id)
      when "fund" then Current.organization.funds.find(id)
      end
    end

    # Back to the page the window was opened on: a campaign's, or Donations.
    def recorded_return_path
      path = params[:return_to].to_s
      path.start_with?("/manage/ticketing/donations") && !path.start_with?("//") ? path : manage_ticket_donations_path
    end

    def set_donation
      @donation = Current.organization.ticket_donations.find(params[:id])
    end

    # Its order's page, where both buttons sit; a donation given by itself
    # has none, and goes back to the Donations page.
    def back_path
      return recorded_return_path if params[:return_to].present?

      @donation.ticket_order_id ? manage_ticket_order_path(@donation.ticket_order_id) : manage_ticket_donations_path
    end
  end
end
