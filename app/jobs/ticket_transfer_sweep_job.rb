# frozen_string_literal: true

# Every few minutes: gifts whose day to arrive has come are emailed, and
# the holders of transferred tickets are notified of a date that moved or
# was canceled and of a ticket that stopped working (TicketTransferNotices).
class TicketTransferSweepJob < ApplicationJob
  queue_as :default

  def perform
    TicketTransferNotices.sweep!
  end
end
