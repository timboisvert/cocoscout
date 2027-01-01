# frozen_string_literal: true

module Manage
  # "Plans and renewals", under Ticket packages (the 1.7 plan's §7,
  # Ticketing::PlansPage): payments that failed, payments coming up, and
  # memberships about to renew. A failed payment on a season or pass paid
  # over time waits here for the box office: Wait for the payment, or End
  # the plan.
  class TicketPlansController < Manage::TicketingBaseController
    before_action :set_plan, only: %i[wait finish stop_renewing]

    def index
      @page = Ticketing::PlansPage.new(Current.organization)
    end

    # Wait for the payment: the card is tried again, and the seats stay held.
    def wait
      payment = @plan.payments.find(params[:payment_id])
      Ticketing::SeatPayments.wait!(payment)
      redirect_to back_path, notice: "We'll try #{@plan.card_words} again over the next 7 days. #{@plan.name.presence || 'The buyer'} is notified by email.", status: :see_other
    rescue Ticketing::SeatPayments::Error => e
      redirect_to back_path, alert: e.message, status: :see_other
    end

    # End the plan: the seats go back on sale, and what was paid is
    # refunded or kept, by the setting the buyer agreed to.
    def finish
      raise ActiveRecord::RecordNotFound unless @plan.over_time?

      Ticketing::SeatPayments.end_unpaid!(@plan, by: Current.user)
      redirect_to back_path, notice: "The plan is ended, and #{@plan.name.presence || 'the buyer'} is notified by email.", status: :see_other
    end

    # Stop renewing, for a member who requested it from the box office.
    def stop_renewing
      raise ActiveRecord::RecordNotFound unless @plan.kind == "membership_renewal"

      Ticketing::PaymentPlans.stop!(@plan, by: Current.user)
      redirect_to back_path, notice: "Renewing is stopped. #{@plan.name.presence || 'The member'} stays a member through #{@plan.subject.ends_on.strftime('%B %-d, %Y')}.", status: :see_other
    end

    private

    def set_plan
      @plan = TicketPaymentPlan.where(organization_id: Current.organization.id, kind: Ticketing::PlansPage::KINDS, status: "active").find(params[:id])
    end

    # Back to where the menu was: the page, or the patron's page.
    def back_path
      patron = Current.organization.patrons.find_by(id: params[:patron_id]) if params[:patron_id].present?
      patron ? manage_patron_path(patron) : manage_ticket_plans_path
    end
  end
end
