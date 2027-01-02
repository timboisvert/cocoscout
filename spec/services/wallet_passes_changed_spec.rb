# frozen_string_literal: true

require "rails_helper"

# A pass in a wallet is only true while every change to a ticket reaches it
# (1.7 plan §5). Tickets change with update_all, where no callback fires, so
# each service that changes one calls WalletPasses.changed! (or, for the date
# itself, show_changed!). This lists them, and finds any new one.
RSpec.describe "Services that change a ticket keep its wallet pass true" do
  # Every service the plan names, and where the check-in itself is written.
  SERVICES = %w[
    app/services/ticket_order_refund.rb
    app/services/ticket_order_exchange.rb
    app/services/ticket_order_settlement.rb
    app/services/ticket_purchase_settlement.rb
    app/services/ticket_pass_credits.rb
    app/services/ticket_door.rb
    app/services/show_changes.rb
    app/services/ticket_show_change.rb
    app/services/ticketing/seat_payments.rb
    app/services/ticketing/seat_payments/date_canceled.rb
  ].freeze

  # TicketDoorActions (the door's taps, replayed) changes a ticket only
  # through TicketDoor, which makes the call. A seat move saves the ticket
  # with callbacks, and Ticket's own callback makes it.
  THROUGH = { "app/services/ticket_door_actions.rb" => "@door.admit",
              "app/services/ticketing/seat_moves.rb" => "ticket.update!(seat: seat",
              "app/models/ticket.rb" => "after_update_commit :wallet_pass_changed" }.freeze

  # Writes to tickets that no pass can care about, and why.
  EXEMPT = {
    "app/services/ticketing/inventory.rb" => "voids reserved tickets of a checkout that ran out: never paid, so never in a wallet",
    "app/jobs/expire_ticket_holds_job.rb" => "the same, for every stale checkout",
    "app/services/ticket_door_actions.rb" => "only fills in who checked a ticket in; the check-in itself is TicketDoor's"
  }.freeze

  # Does this code write tickets without callbacks: the status, the time it
  # was checked in, the seat, or what replaced it? The receiver is on the
  # line, or on the line above when the call starts its own.
  FIELDS = /\b(status|checked_in_at|seat_id|replaced_by_id):/
  RECEIVER = /\btickets\b|\bTicket\.|\b(row|ticket)\z/

  def writes_tickets?(source)
    lines = source.lines
    lines.each_with_index.any? do |line, index|
      before, call, after = line.partition(/\.update_(all|columns)\(/)
      next false if call.empty? || !after.match?(FIELDS)

      receiver = before.strip.empty? && index.positive? ? lines[index - 1] : before
      receiver.rstrip.match?(RECEIVER)
    end
  end

  it "calls WalletPasses from each of them" do
    missing = SERVICES.reject { |path| Rails.root.join(path).read.match?(/WalletPasses\.(changed!|show_changed!)/) }
    expect(missing).to be_empty, "These change tickets without telling WalletPasses: #{missing.join(', ')}"
  end

  it "reaches the door's replayed taps through TicketDoor, and a seat move through the ticket's own callback" do
    THROUGH.each { |path, call| expect(Rails.root.join(path).read).to include(call) }
  end

  it "has no other code that changes a ticket's status, seat, or check-in behind a pass's back" do
    known = SERVICES + EXEMPT.keys
    found = Rails.root.glob("app/{services,jobs,models,controllers}/**/*.rb").filter_map do |file|
      path = file.relative_path_from(Rails.root).to_s
      next if known.include?(path) || path.start_with?("app/services/wallet_passes")

      path if writes_tickets?(file.read)
    end
    expect(found).to be_empty, "#{found.join(', ')} writes tickets with update_all or update_columns. " \
                               "Call WalletPasses.changed!(tickets) there and add it to SERVICES, or add it to EXEMPT with the reason."
  end

  it "finds the writes it is looking for" do
    %w[app/services/ticket_order_refund.rb app/services/ticket_door.rb app/services/ticket_pass_credits.rb app/services/ticketing/inventory.rb].each do |path|
      expect(writes_tickets?(Rails.root.join(path).read)).to be(true), "#{path} no longer matches: the check has gone blind"
    end
  end
end
