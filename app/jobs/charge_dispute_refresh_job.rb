# frozen_string_literal: true

# Every hour: asks Stripe where each open dispute stands, so a notice stops
# asking for a response once one was sent, and a won dispute's money comes
# back even if its event never arrived (TicketDispute.refresh_all!).
class ChargeDisputeRefreshJob < ApplicationJob
  queue_as :default

  def perform
    TicketDispute.refresh_all!
  end
end
