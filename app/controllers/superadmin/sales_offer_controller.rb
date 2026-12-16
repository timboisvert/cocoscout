# frozen_string_literal: true

module Superadmin
  # Sales, The offer: free months for an organization that signs up by a
  # day, set once and named by every email that mentions it.
  class SalesOfferController < SalesController
    def show
      @offer = ::Sales::Offer.current
      started = Lead.where.not(offer_started_at: nil).includes(:organization).to_a
      @offered_count = Lead.where.not(offered_at: nil).count
      @started_count = started.size
      @kept_count = started.count { |lead| lead.organization && !lead.organization.comped? && lead.organization.on_paid_plan? }
      @next_end = started.filter_map { |lead| lead.organization&.comped_until if lead.organization&.comped? }.min&.to_date
      @named_count = Lead.where.not(offer: nil).count
    end

    def update
      offer = ::Sales::Offer.current
      return save(offer, on: params[:on] == "1") if params.key?(:on)

      ends_on = day_from(params[:ends_on])
      months, nonprofit = params.values_at(:months, :nonprofit_months).map(&:to_i)
      return back(alert: "Choose from 1 to 12 months.") unless [ months, nonprofit ].all? { |count| count.between?(1, 12) }
      return back(alert: "Choose a last day to sign up that hasn't passed.") if ends_on.nil? || ends_on.past?

      ::Sales::Offer.save!(months: months, nonprofit_months: nonprofit, ends_on: ends_on, on: offer.on)
      back "The offer was saved. Every email that hasn't gone out uses it."
    end

    private

    def save(offer, on:)
      ::Sales::Offer.save!(months: offer.months, nonprofit_months: offer.nonprofit_months, ends_on: offer.ends_on, on: on)
      back(on ? "The offer is on." : "The offer is off. Anyone already written to still gets the offer their email named.")
    end

    def back(notice = nil, alert: nil) = redirect_to(superadmin_sales_offer_path, notice: notice, alert: alert, status: :see_other)
  end
end
