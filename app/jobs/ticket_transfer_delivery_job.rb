# frozen_string_literal: true

# Emails whoever received tickets their tickets (TicketTransfers.deliver!),
# off the request thread: the codes take a moment to draw.
class TicketTransferDeliveryJob < ApplicationJob
  queue_as :default

  def perform(token)
    TicketTransfers.deliver!(token)
  end
end
