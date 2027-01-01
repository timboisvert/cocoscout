# frozen_string_literal: true

# Your account (/tickets/<org>/account, the 1.7 plan): a buyer's own page
# for one organization. Sign in with an emailed 6-digit code
# (Ticketing::BuyerVerification, the thirty-day cookie of VerifiedBuyer),
# then see upcoming tickets, past orders, a membership, and a season's
# seats, all under the email that signed in and nobody else's. It took the
# signed-in parts of the members page and the subscriber's page.
class TicketAccountsController < TicketsController
  skip_forgery_protection only: %i[code verify signout]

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

  private

  # The email this browser proved with a code. One that came in by a
  # membership's own link proved nothing about the email.
  def proved_email
    verified_buyer_email(@organization) unless verified_membership_id(@organization)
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
    rows += TicketPassHolding.where(organization_id: @organization.id, holder_email: @email).where.not(status: "pending").includes(:ticket_pass).map do |holding|
      [ holding.paid_at || holding.created_at, holding.ticket_pass.name, holding.total_cents ]
    end
    rows.sort_by(&:first).reverse.first(30)
  end

  def account_path(**extra)
    tickets_account_path(org: @ticketing_profile.slug, **embed_params, **extra.compact)
  end
end
