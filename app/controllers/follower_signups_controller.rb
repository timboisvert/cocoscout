# frozen_string_literal: true

# A list's public sign-up page (FollowerSignup; newsletters plan, step 8):
# /m/<the list's short code>. It is where an organization's QR code and
# profile link go, and what the form on its own website posts to. No
# sign-in. The guards are the ticket page's Follow box's: a hidden trap
# field, a limit on tries, and one email to confirm the address before
# anyone is on a list.
#
# Until 2026-12-07 the address was /follow/<a ten-character key>. Those are
# on profiles and printed QR codes, so they go on to the list's /m/ address
# for good (#moved), and a form on a website that still posts to one is
# taken as before.
class FollowerSignupsController < ApplicationController
  allow_unauthenticated_access
  # The form on an organization's own website posts here from another site,
  # where there is no session to carry a token.
  skip_forgery_protection only: :create
  layout "storefront"

  rate_limit to: 8, within: 10.minutes, only: :create, name: "follower_signup", with: lambda {
    redirect_to(params[:code] ? mailing_list_signup_path(code: params[:code]) : old_follow_signup_path(key: params[:key]),
                alert: "Too many tries. Wait a few minutes and try again.")
  }

  before_action :set_list, only: %i[show create]

  def show
    @sent = params[:sent].present?
    @email = flash[:signup_email]
  end

  # An address from before the short codes: on to the list's own, for good.
  def moved
    list = FollowerSignup.moved_list_for(params[:key])
    raise ActiveRecord::RecordNotFound unless list

    flash.keep
    redirect_to mailing_list_signup_path(code: list.short_code!), status: :moved_permanently
  end

  # The address went in. The page answers the same way whatever happens to
  # it, so it never says whether an address is on a list.
  def create
    # A filled-in trap field (tickets/_bot_trap): nothing is sent, and the page says the same.
    if params[:website].present?
      Rails.logger.warn("[FollowerSignups] honeypot tripped ip=#{request.remote_ip}")
      return redirect_to(mailing_list_signup_path(code: @list.short_code!, sent: 1), status: :see_other)
    end

    unless FollowerSignup.request!(@list, params[:email], name: params[:name], urls: self)
      return redirect_to(mailing_list_signup_path(code: @list.short_code!), alert: "Enter an email address to sign up.", status: :see_other)
    end

    flash[:signup_email] = params[:email].to_s.strip.downcase
    redirect_to mailing_list_signup_path(code: @list.short_code!, sent: 1), status: :see_other
  end

  # The link in the email.
  def confirm
    @list, @email, name = FollowerSignup.read(params[:token])
    storefront_for(@list&.organization)
    return unless @list

    follower = FollowerSignup.confirm!(@list, @email, name: name)
    @joined = follower&.subscribed? == true && !EmailSuppression.suppressed?(@email) &&
              @list.mailing_list_memberships.exists?(follower_id: follower.id)
  end

  private

  # The list by its short code, or by its old key when a form on a website
  # still posts to the address it was given before the short codes.
  def set_list
    @list = params[:code] ? FollowerSignup.list_for(params[:code]) : FollowerSignup.moved_list_for(params[:key])
    raise ActiveRecord::RecordNotFound unless @list

    storefront_for(@list.organization)
  end

  # The storefront layout, without ticketing's header and "Tickets sold by"
  # line: an organization has this page whether or not it sells tickets.
  def storefront_for(organization)
    @organization = organization
    @storefront_organization = organization
    @storefront_sold_line = ""
    @storefront_brand = "Sent with CocoScout"
    @storefront_no_header = true
    profile = organization&.ticketing_profile
    @page_colors = PageColors.for(profile) if profile&.enabled?
  end
end
