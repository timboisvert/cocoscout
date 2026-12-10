# frozen_string_literal: true

# Every few minutes: unpaid checkouts whose ten-minute hold ran out are marked
# expired: ticket orders, and course registrations the same way. Their seats
# already count as free (Ticketing::Inventory and CourseOffering ignore a
# lapsed hold); this keeps the lists honest. A payment that still arrives
# later is handled by TicketOrderSettlement / CourseCheckoutSettlement.
class ExpireTicketHoldsJob < ApplicationJob
  queue_as :default

  def perform
    # Money a lapsed hold drew from a gift certificate goes back on it first.
    TicketGiftCertificates.release_stale!
    # The API's own checkouts among them, read before they're marked: the
    # tool that made each one hears checkout.expired.
    through_api = TicketOrder.stale.where.not(api_key_id: nil).pluck(:id)
    TicketOrder.stale.update_all(status: "expired", updated_at: Time.current)
    Webhooks.checkouts_expired(TicketOrder.where(id: through_api, status: "expired").includes(:organization, :tickets)) if through_api.any?
    TicketPurchase.stale.update_all(status: "expired", updated_at: Time.current)
    # Their tickets let go of their seats: a seat takes one live ticket, and
    # a reserved ticket counts as one until it is void.
    Ticket.where(status: "reserved").where.not(seat_id: nil).where(ticket_order_id: TicketOrder.where(status: "expired").select(:id))
          .update_all(status: "void", updated_at: Time.current)
    CourseRegistration.stale.update_all(status: "expired", updated_at: Time.current)
    # Seats a lapsed hold gave back go to the waitlist.
    WaitlistOfferJob.perform_later if TicketWaitlistEntry.live.exists?
  end
end
