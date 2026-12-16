# frozen_string_literal: true

# The link at the foot of every sales email, and mail apps' one-click
# unsubscribe, which posts here. One press, nothing to fill in, and it's for
# good: an address on the list is left out of every sheet after it.
class SalesUnsubscribesController < ApplicationController
  allow_unauthenticated_access
  # The token is the key; a mail app posts without a session.
  skip_forgery_protection only: %i[create undo]
  layout "storefront"

  before_action :set_email

  # Shows the page; its form posts on load (submit-on-load), so a link
  # checker that only fetches the page can't unsubscribe anyone.
  def show
    @stopped = SalesStop.find_by(email: @email)
  end

  def create
    SalesStop.stop!(@email, reason: "unsubscribed")
    return head(:ok) if params["List-Unsubscribe"] == "One-Click"

    redirect_to sales_unsubscribe_path(token: params[:token]), status: :see_other
  end

  # Pressed by mistake. Only what this page did is undone.
  def undo
    stop = SalesStop.find_by(email: @email, reason: "unsubscribed")
    if stop
      stop.destroy!
      Lead.joins(:lead_contacts).where(lead_contacts: { email: @email }, stage: "unsubscribed").distinct.find_each { |lead| lead.move_to!("not_now", because: "Asked to be put back on the list.") }
    end
    redirect_to sales_unsubscribe_path(token: params[:token], back: 1), status: :see_other
  end

  private

  def set_email
    response.headers["X-Robots-Tag"] = "noindex"
    @storefront_brand = "CocoScout"
    @storefront_sold_line = ""
    @email = Sales::Unsubscribe.email(params[:token].to_s)
    redirect_to(Sales::Settings.main_site, allow_other_host: true) if @email.nil?
  end
end
