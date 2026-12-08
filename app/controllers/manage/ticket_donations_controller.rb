# frozen_string_literal: true

module Manage
  # Donations in Ticketing (Tim, 2026-12-08): from an order's page, sending
  # a donation's receipt again and refunding it (Ticketing::Donations); and
  # the donation page's code as a sign to print.
  class TicketDonationsController < Manage::TicketingBaseController
    before_action :set_donation, only: %i[resend refund]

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

    private

    def set_donation
      @donation = Current.organization.ticket_donations.find(params[:id])
    end

    # Its order's page, where both buttons sit.
    def back_path
      @donation.ticket_order_id ? manage_ticket_order_path(@donation.ticket_order_id) : manage_ticketing_path
    end
  end
end
