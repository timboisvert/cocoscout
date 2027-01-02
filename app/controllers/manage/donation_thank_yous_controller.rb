# frozen_string_literal: true

module Manage
  # Thank-yous for donors (DonationThankYou, the 1.7 plan, section 4), on
  # Ticketing settings → Donations: a gift certificate by the size of the
  # donation, added and changed in a window, removed from its dot menu.
  class DonationThankYousController < Manage::TicketingBaseController
    before_action :set_thank_you, only: %i[update destroy]

    def create
      save(Current.organization.donation_thank_yous.new, "Added.")
    end

    def update
      save(@thank_you, "Saved.")
    end

    def destroy
      @thank_you.destroy!
      redirect_to back, status: :see_other, notice: "Removed. Donors who already received this thank-you keep their gift certificates."
    end

    # The switch, by itself (the Donations form saves it too).
    def enabled
      TicketingProfile.for(Current.organization).update!(donation_thanks_enabled: params[:enabled] == "1")
      redirect_to back, status: :see_other, notice: "Saved."
    end

    private

    def back = manage_ticketing_settings_section_path(section: "donations")

    def set_thank_you
      @thank_you = Current.organization.donation_thank_yous.find(params[:id])
    end

    def save(thank_you, notice)
      in_tickets = params[:worth] == "tickets"
      thank_you.assign_attributes(floor_cents: cents(params[:floor]).to_i,
                                  amount_cents: in_tickets ? 0 : cents(params[:amount]).to_i,
                                  tickets_count: in_tickets ? params[:tickets].to_i : nil)
      if thank_you.save
        redirect_to back, status: :see_other, notice: notice
      else
        redirect_to back, status: :see_other, alert: thank_you.errors.full_messages.to_sentence
      end
    end

    def cents(raw)
      amount = raw.to_s.delete("$,").strip
      amount.empty? ? nil : (BigDecimal(amount) * 100).round.to_i
    rescue ArgumentError
      nil
    end
  end
end
