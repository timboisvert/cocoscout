# frozen_string_literal: true

# "Add to Apple Wallet" and "Add to Google Wallet" (1.7 plan §5), for a whole
# order (its private link, as TicketOrdersController) or one ticket (its
# code, as the ticket's own page). Apple's answer is the pass itself, or an
# order's passes in one bundle; Google's is a redirect to its save page. In
# the apps these addresses open in Safari (the path configuration), since a
# web view can't add a pass.
class WalletPassesController < ApplicationController
  allow_unauthenticated_access

  before_action :set_order, only: %i[order_apple order_google]
  before_action :set_ticket, only: %i[ticket_apple ticket_google]

  COULD_NOT = "We couldn't add that to your wallet. Your tickets are still here, and the code on each one gets you in."

  def order_apple
    send_apple(WalletPasses.tickets_of(@order).first(WalletPasses::BUNDLE_LIMIT))
  end

  def order_google
    send_google(WalletPasses.tickets_of(@order))
  end

  def ticket_apple
    send_apple(good_ticket)
  end

  def ticket_google
    send_google(good_ticket)
  end

  private

  def set_order
    @order = TicketOrder.includes(tickets: %i[ticket_tier seat seat_section], ticket_listing: [ :organization, :production, { show: %i[location location_space] } ])
                        .find_by!(token: params[:token])
    @back = tickets_order_path(token: @order.token)
    use_time_zone_of(@order.ticket_listing.organization)
  end

  def set_ticket
    found = Ticket.find_by!(code: params[:code])
    # A code from an earlier email adds the ticket that replaced it.
    @ticket = found.current
    @back = tickets_ticket_path(code: @ticket.code)
    use_time_zone_of(@ticket.ticket_listing.organization)
  end

  def good_ticket
    @ticket.ticket_order.paid? && Ticket::SOLD_STATUSES.include?(@ticket.status) ? [ @ticket ] : []
  end

  def send_apple(tickets)
    return redirect_to(@back, alert: COULD_NOT) unless WalletPasses.apple? && tickets.any?

    passes = tickets.map { |ticket| WalletPasses.for(ticket) }
    slug = tickets.first.ticket_listing.slug
    if passes.one?
      send_data WalletPasses::ApplePass.new(passes.first).to_pkpass, filename: "#{slug}.pkpass", type: WalletPasses::ApplePass::PKPASS, disposition: "inline"
    else
      send_data WalletPasses::ApplePass.bundle(passes), filename: "#{slug}.pkpasses", type: WalletPasses::ApplePass::PKPASSES, disposition: "inline"
    end
  rescue OpenSSL::OpenSSLError => e
    Rails.error.report(e, handled: true)
    redirect_to @back, alert: COULD_NOT
  end

  def send_google(tickets)
    return redirect_to(@back, alert: COULD_NOT) unless WalletPasses.google? && tickets.any?

    passes = tickets.map { |ticket| WalletPasses.for(ticket) }
    redirect_to WalletPasses::Google.save_url(passes), allow_other_host: true
  rescue WalletPasses::Google::Error, JSON::ParserError, OpenSSL::OpenSSLError, Net::OpenTimeout, Net::ReadTimeout, SocketError, SystemCallError,
         Signet::AuthorizationError => e
    Rails.error.report(e, handled: true)
    redirect_to @back, alert: COULD_NOT
  end
end
