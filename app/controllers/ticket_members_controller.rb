# frozen_string_literal: true

# The members page (/tickets/<org>/members, advanced ticketing §2b): the
# levels on sale with their perks and a Join button. Signing in and a
# member's card are on Your account (TicketAccountsController, 1.7). Box
# office rules apply: the organization's ticketing must be enabled.
class TicketMembersController < TicketsController
  skip_forgery_protection only: %i[join code verify signout]

  def show
    @levels = @organization.ticket_membership_levels.on_sale.in_order.to_a
    return redirect_to(tickets_account_path(org: @ticketing_profile.slug, email: params[:email], **embed_params)) if params[:email].present?

    @membership = current_membership(@organization)
  end

  def join
    return redirect_to(members_path) if params[:website].present?

    level = @organization.ticket_membership_levels.on_sale.find(params[:level_id])
    purchase = Ticketing::Memberships.start!(level: level, email: verified_buyer_email(@organization))
    redirect_to tickets_membership_purchase_path(token: purchase.token, **embed_params)
  rescue Ticketing::Memberships::Error => e
    redirect_to members_path, alert: e.message
  end

  # The members page's own sign-in moved to Your account (1.7). A code
  # step someone still has open lands there, with the email carried over.
  def code
    redirect_to tickets_account_path(org: @ticketing_profile.slug, **embed_params)
  end

  def verify
    redirect_to tickets_account_path(org: @ticketing_profile.slug, email: params[:email].presence, **embed_params)
  end

  def signout
    forget_buyer!(@organization)
    redirect_to members_path, notice: "You're signed out."
  end

  private

  def members_path(**extra)
    tickets_members_path(org: @ticketing_profile.slug, **embed_params, **extra)
  end
end
