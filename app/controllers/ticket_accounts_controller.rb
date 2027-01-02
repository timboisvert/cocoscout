# frozen_string_literal: true

# Your account (/tickets/<org>/account, the 1.7 plan): a buyer's own page
# for one organization. Sign in with an emailed 6-digit code
# (Ticketing::BuyerVerification, the thirty-day cookie of VerifiedBuyer),
# then see upcoming tickets, past orders, a membership, and a season's
# seats, all under the email that signed in and nobody else's. It took the
# signed-in parts of the members page and the subscriber's page.
class TicketAccountsController < TicketsController
  skip_forgery_protection only: %i[code verify signout stop_plan card pay_rest remove_card]

  def show
    @email = proved_email
    return sign_in_step unless @email

    orders = @organization.ticket_orders.was_paid.where(buyer_email: @email).includes(:tickets, ticket_listing: :show).to_a
    @upcoming = orders.select { |order| order.status.in?(%w[paid partially_refunded]) && order.ticket_listing.show.date_and_time >= Time.current.beginning_of_day }
                      .sort_by { |order| order.ticket_listing.show.date_and_time }
    @name = orders.filter_map(&:buyer_name).last
    @membership = @organization.ticket_memberships.where(holder_email: @email, status: %w[active expired]).includes(:level).order(ends_on: :desc).first
    @subscriptions = @organization.ticket_subscriptions.where(buyer_email: @email).where.not(status: %w[pending canceled]).includes(:ticket_pass).order(created_at: :desc).to_a
    @name ||= @membership&.holder_name.presence || @subscriptions.first&.buyer_name
    # Renewing on the card, or paying monthly (Ticketing::PaymentPlans).
    @plan = @membership && TicketPaymentPlan.for_membership(@membership).active.includes(:payments, :patron).first
    # Monthly donations (Ticketing::MonthlyGiving).
    @monthly_gifts = Ticketing::MonthlyGiving.scope(@organization).active.where(email: @email).includes(:payments, :patron).to_a
    @name ||= @monthly_gifts.first&.name
    @certificates = TicketGiftCertificates.waiting_for(@organization, @email).to_a
    @received = received_rows
    # A season or pass being paid over time (Ticketing::SeatPayments): its
    # payments and its held dates have cards of their own.
    @seat_plans = Ticketing::SeatPayments.scope(@organization).active.where(email: @email, subject_type: "TicketPurchase").includes(:payments, :patron, :subject).to_a
    @name ||= @seat_plans.first&.name
    held = @seat_plans.select { |plan| plan.subject.ticket_orders.any? }.map(&:subject_id)
    @subscriptions.reject! { |subscription| held.include?(subscription.ticket_purchase_id) }
    # The card a subscriber saved to renew with one button (Ticketing::SeasonCards).
    @season_cards = Ticketing::SeasonCards.plans.active.where(organization_id: @organization.id, email: @email, subject: @subscriptions).includes(:patron).index_by(&:subject_id)
    @past = past_rows(orders - @upcoming)
  end

  def code
    return redirect_to(account_path) if params[:website].present?

    email = Ticketing::BuyerVerification.send_code!(@organization, params[:email])
    redirect_to account_path(email: email)
  rescue Ticketing::BuyerVerification::Error => e
    redirect_to account_path(email: (params[:email] if params[:again])), alert: e.message
  end

  def verify
    email = params[:email].to_s.strip.downcase
    Ticketing::BuyerVerification.check!(@organization, email, params[:code].to_s.delete("^0-9"))
    verify_buyer!(@organization, email)
    redirect_to account_path
  rescue Ticketing::BuyerVerification::Error => e
    redirect_to account_path(email: email), alert: e.message
  end

  def signout
    forget_buyer!(@organization)
    redirect_to account_path, notice: "You're signed out."
  end

  # Pay the rest now: what's left on a season or pass paid over time, in one
  # charge on the saved card, from the pink window (Ticketing::SeatPayments).
  def pay_rest
    plan = my_plans.where(kind: Ticketing::SeatPayments::KIND).find_by!(token: params[:token])
    rest = Ticketing::SeatPayments.rest_line(plan)
    # The window named an amount: only that amount is ever charged.
    if rest && params[:amount].to_i != rest.total_cents
      return redirect_to(account_path, alert: "The amount left changed, so nothing was charged. Check it below, then pay.")
    end
    Ticketing::SeatPayments.pay_rest!(plan)
    redirect_to account_path, notice: (Ticketing::SeatPayments.credits?(plan.subject) ? "It's paid off, and all of your credits are on your pass." : "It's paid off. Your tickets are on their way to your email.")
  rescue Ticketing::SeatPayments::Error => e
    redirect_to account_path, alert: e.message
  end

  # Remove the card a subscriber saved to renew next season (Ticketing::SeasonCards).
  def remove_card
    plan = my_plans.where(kind: Ticketing::SeasonCards::KIND).find_by!(token: params[:token])
    Ticketing::SeasonCards.remove!(plan)
    redirect_to account_path, notice: "Your card is removed. You can still renew by paying with any card."
  end

  # Stop renewing, or stop paying monthly: one click, from the pink window.
  def stop_plan
    plan = my_plans.where.not(kind: [ Ticketing::SeatPayments::KIND, Ticketing::SeasonCards::KIND ]).find_by!(token: params[:token])
    if plan.kind == Ticketing::MonthlyGiving::KIND
      Ticketing::MonthlyGiving.stop!(plan)
      return redirect_to(account_path, notice: "Your monthly donation has stopped. You won't be charged again.")
    end
    Ticketing::PaymentPlans.stop!(plan)
    through = plan.subject.is_a?(TicketMembership) ? " You stay a member through #{plan.subject.ends_on.strftime('%B %-d, %Y')}." : ""
    redirect_to account_path, notice: "You won't be charged again.#{through}"
  end

  # Change card: the card processor's own page, and back.
  def card
    patron = my_plans.where(status: "active").includes(:patron).first&.patron
    return redirect_to(account_path) unless patron

    session = Ticketing::SavedCards.change_session!(patron,
                                                    success_url: "#{tickets_account_card_done_url(org: @ticketing_profile.slug)}?session_id={CHECKOUT_SESSION_ID}",
                                                    cancel_url: tickets_account_url(org: @ticketing_profile.slug))
    redirect_to session.url, allow_other_host: true
  rescue Stripe::StripeError => e
    Rails.logger.error("[TicketAccounts] change card: #{e.message}")
    redirect_to account_path, alert: "We couldn't open the page to change your card. Please try again."
  end

  def card_done
    patron = my_plans.where(status: "active").includes(:patron).first&.patron
    return redirect_to(account_path) unless patron && params[:session_id].present?

    Ticketing::SavedCards.finish_change!(patron, params[:session_id])
    redirect_to account_path, notice: "Your card is changed. We'll charge #{Ticketing::SavedCards.words(patron)} from now on."
  rescue Ticketing::SavedCards::Error, Stripe::StripeError => e
    Rails.logger.error("[TicketAccounts] card done: #{e.message}")
    redirect_to account_path, alert: "That card wasn't saved. Your payments stay on the card you had."
  end

  private

  # The plans under the email that signed in, and nobody else's.
  def my_plans
    email = proved_email
    raise ActiveRecord::RecordNotFound unless email

    TicketPaymentPlan.where(organization_id: @organization.id, email: email)
  end

  # The email this browser proved with a code. One that came in by a
  # membership's own link proved nothing about the email.
  def proved_email
    verified_buyer_email(@organization) unless verified_membership_id(@organization)
  end

  # Tickets transferred or given to this email, for dates still to come:
  # one row per transfer, with how many of its tickets still stand.
  def received_rows
    TicketTransfer.where(organization_id: @organization.id).live.sent.where("LOWER(to_email) = ?", @email)
                  .includes(ticket: { ticket_listing: :show }).group_by(&:token).filter_map do |_, transfers|
      good = transfers.select(&:current_ticket)
      listing = good.first&.current_ticket&.ticket_listing
      next unless listing && listing.show.date_and_time >= Time.current.beginning_of_day

      [ good.first, listing, good.size ]
    end.sort_by { |_, listing, _| listing.show.date_and_time }
  end

  def sign_in_step
    @code_email = params[:email].to_s.strip.downcase.presence
    render :sign_in
  end

  # Past orders, newest first: tickets for dates gone by, memberships, and
  # passes. [ date, what, cents ]
  def past_rows(orders)
    rows = orders.reject { |order| order.ticket_purchase_id }.map do |order|
      count = order.tickets.size
      [ order.paid_at || order.created_at, "#{order.ticket_listing.display_title}, #{count == 1 ? '1 ticket' : "#{count} tickets"}", order.total_cents ]
    end
    rows += @organization.ticket_memberships.where(holder_email: @email).where.not(status: "pending").includes(:level).map do |membership|
      [ membership.paid_at || membership.created_at, "#{membership.level.name}, for #{membership.level.period_words}", membership.total_cents ]
    end
    # Paid over time, each payment is a row of its own (below), not the pass.
    over_time = Ticketing::SeatPayments.scope(@organization).where(email: @email, subject_type: "TicketPurchase").where.not(status: "pending").includes(:payments, :subject).to_a
    rows += TicketPassHolding.where(organization_id: @organization.id, holder_email: @email).where.not(status: "pending")
                             .where.not(ticket_purchase_id: over_time.map(&:subject_id)).includes(:ticket_pass).map do |holding|
      [ holding.paid_at || holding.created_at, holding.ticket_pass.name, holding.total_cents ]
    end
    rows += over_time.flat_map do |plan|
      name = Ticketing::SeatPayments.pass_for(plan.subject)&.name
      plan.payments.select { |payment| payment.paid_at }.map { |payment| [ payment.paid_at, "#{name}, payment #{payment.position} of #{plan.payments_count}", payment.total_cents ] }
    end
    rows.sort_by(&:first).reverse.first(30)
  end

  def account_path(**extra)
    tickets_account_path(org: @ticketing_profile.slug, **embed_params, **extra.compact)
  end
end
