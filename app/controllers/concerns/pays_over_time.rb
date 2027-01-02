# frozen_string_literal: true

# A checkout for a season or a multi-show pass that can be paid over time
# (Ticketing::SeatPayments), and a season's box to keep the card for next
# season's renewal (Ticketing::SeasonCards). Shared by the two checkouts a
# pass has: TicketCheckoutsController (a pass with dates, a series) and
# TicketPassPurchasesController (a pass with credits, a season whose
# subscribers choose their dates).
module PaysOverTime
  extend ActiveSupport::Concern

  private

  # The first payment is made and the rest are under way.
  def paying_over_time?(purchase)
    Ticketing::SeatPayments.plan_for(purchase)&.active? || false
  end

  # "Pay in full", "2 payments", "4 payments", or "Monthly": each is a link
  # back to the checkout with ?pay=, so the page is drawn again with that
  # choice's payments. True when it answered.
  def chose_way_to_pay?(purchase, back)
    return false unless purchase && params[:pay].present?

    Ticketing::SeatPayments.choose!(purchase, params[:pay].to_s)
    redirect_to back
    true
  rescue Ticketing::SeatPayments::Error => e
    redirect_to back, alert: e.message
    true
  end

  def load_ways_to_pay(purchase)
    @pay_choices = purchase ? Ticketing::SeatPayments.choices(purchase) : []
    @pay_plan = @pay_choices.any? ? Ticketing::SeatPayments.pending_plan(purchase) : nil
    @season_card_offered = purchase.present? && Ticketing::SeasonCards.offered?(purchase)
  end

  # At Pay: the payments the buyer agreed to, and the box to keep the card.
  # Returns an error's words, or nil.
  def agree_to_way_to_pay(purchase, email:, name:)
    @pay_plan = Ticketing::SeatPayments.pending_plan(purchase)
    # What the page showed is what's charged: a choice that changed since
    # is shown again, never paid some other way.
    shown = params[:pay_choice].to_s
    if shown.present? && shown != (@pay_plan ? @pay_plan.consent["choice"] : "full")
      return "The ways to pay changed while this page was open. Reload the page, then choose again."
    end
    if @pay_plan
      error = Ticketing::SeatPayments.agree!(@pay_plan, agreed: params[:plan_ok] == "1", email: email, name: name, request: request)
      return error if error
    end
    Ticketing::SeasonCards.choose!(purchase, save: params[:save_card] == "1", email: email, name: name, request: request)
    nil
  end

  # What the card pays today: the first payment, or all of it.
  def due_now_cents(default)
    @pay_plan ? @pay_plan.payments.first.total_cents : default
  end

  # The card is saved as it pays, for the payments to come or for next
  # season's renewal. Empty when neither was chosen.
  def keep_card_params(purchase, email:, name:)
    return Ticketing::SeatPayments.intent_params(@pay_plan) if @pay_plan

    Ticketing::SeasonCards.intent_params(purchase, email: email, name: name)
  end
end
