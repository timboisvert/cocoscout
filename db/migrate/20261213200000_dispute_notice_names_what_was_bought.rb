# frozen_string_literal: true

# The disputed-charge notice names what was bought (an order, a pass, a
# membership, a donation, or a course seat), since a dispute can now be on
# something bought without a ticket order (TicketDispute).
class DisputeNoticeNamesWhatWasBought < ActiveRecord::Migration[8.1]
  def up
    TicketingTemplates.ensure!(keys: %w[ticketing_dispute], overwrite: true)
  end

  def down; end
end
