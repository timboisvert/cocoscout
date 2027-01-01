# frozen_string_literal: true

require "rails_helper"

# Tickets in Apple Wallet and Google Wallet (1.7 plan §5): a pass per ticket,
# and the one call that keeps passes true when tickets change.
RSpec.describe WalletPasses do
  include ActiveJob::TestHelper
  include_context "with tickets for a wallet"

  it "is there only for the wallets whose keys are set" do
    wallets
    expect([ described_class.apple?, described_class.google?, described_class.any? ]).to eq([ false, false, false ])
    wallets(:apple)
    expect([ described_class.apple?, described_class.google?, described_class.any? ]).to eq([ true, false, true ])
    wallets(:google)
    expect([ described_class.apple?, described_class.google? ]).to eq([ false, true ])
  end

  it "makes a ticket's pass once, with a serial and a token of its own" do
    pass = described_class.for(ticket)
    expect(pass.serial).to be_present
    expect(pass.auth_token.length).to be >= 32
    expect(described_class.for(ticket)).to eq(pass)
    expect(described_class.for(tickets.last).serial).not_to eq(pass.serial)
  end

  it "offers only an order's good tickets" do
    expect(described_class.tickets_of(order)).to eq(tickets)
    tickets.last.update!(status: "refunded")
    expect(described_class.tickets_of(order.reload)).to eq([ ticket ])
    order.update!(status: "pending")
    expect(described_class.tickets_of(order)).to eq([])
  end

  describe ".changed!" do
    it "does nothing for tickets nobody added to a wallet" do
      wallets(:apple, :google)
      expect { described_class.changed!(tickets) }.not_to have_enqueued_job
    end

    it "marks the passes changed and sends for the phones, from tickets, ids, or a relation" do
      wallets(:apple, :google)
      pass = described_class.for(ticket)
      pass.update_columns(changed_at: 1.day.ago)

      [ [ ticket ], [ ticket.id ], Ticket.where(id: ticket.id), ticket ].each do |given|
        pass.update_columns(changed_at: 1.day.ago)
        expect { described_class.changed!(given) }
          .to have_enqueued_job(WalletPassApplePushJob).with([ pass.id ]).and have_enqueued_job(WalletPassGoogleUpdateJob).with([ pass.id ])
        expect(pass.reload.changed_at).to be > 1.minute.ago
      end
    end

    it "still marks the pass with no wallet set up, and queues nothing" do
      wallets
      pass = described_class.for(ticket)
      pass.update_columns(changed_at: 1.day.ago)
      expect { described_class.changed!([ ticket ]) }.not_to have_enqueued_job
      expect(pass.reload.changed_at).to be > 1.minute.ago
    end

    it "never raises: a wallet is never why a refund fails" do
      allow(WalletPass).to receive(:where).and_raise(ActiveRecord::StatementInvalid, "boom")
      expect { described_class.changed!([ ticket ]) }.not_to raise_error
    end
  end

  describe "when the tickets change" do
    before { wallets(:apple) }

    let!(:pass) { described_class.for(ticket).tap { |made| made.update_columns(changed_at: 1.day.ago) } }

    it "says so on a check-in and when it's taken back" do
      door = TicketDoor.new(listing, nil)
      expect { door.admit(ticket) }.to have_enqueued_job(WalletPassApplePushJob)
      expect(WalletPasses::Facts.new(ticket.reload).state).to eq(:used)

      pass.update_columns(changed_at: 1.day.ago)
      expect { door.uncheck([ ticket ]) }.to have_enqueued_job(WalletPassApplePushJob)
      expect(pass.reload.changed_at).to be > 1.minute.ago
      expect(WalletPasses::Facts.new(ticket.reload).state).to eq(:active)
    end

    it "says so when the ticket is saved with a new seat, holder, or status, and not for anything else" do
      expect { ticket.update!(holder_name: "Sam Holder") }.to have_enqueued_job(WalletPassApplePushJob).once
      expect(pass.reload.changed_at).to be > 1.minute.ago
      expect { ticket.update!(external_barcode: "EB-1") }.not_to have_enqueued_job(WalletPassApplePushJob)
    end

    it "says so when the date moves, changes rooms, or is canceled" do
      expect { show.update!(date_and_time: show.date_and_time + 1.hour) }.to have_enqueued_job(WalletPassApplePushJob)
      expect(pass.reload.changed_at).to be > 1.minute.ago

      pass.update_columns(changed_at: 1.day.ago)
      expect { show.update!(canceled: true) }.to have_enqueued_job(WalletPassApplePushJob)
      expect(pass.reload.changed_at).to be > 1.minute.ago
      facts = WalletPasses::Facts.new(ticket.reload)
      expect([ facts.state, facts.inactive_words ]).to eq([ :inactive, "This show was canceled." ])
    end

    it "sends Google the date too, with the news, once a ticket for it is in Google Wallet" do
      wallets(:apple, :google)
      expect { show.update!(date_and_time: show.date_and_time + 1.hour) }.not_to have_enqueued_job(WalletPassGoogleClassJob)

      pass.update_columns(google_saved_at: Time.current)
      expect { show.update!(date_and_time: show.date_and_time + 2.hours) }.to have_enqueued_job(WalletPassGoogleClassJob).with(listing.id, "moved")
      expect { show.update!(canceled: true) }.to have_enqueued_job(WalletPassGoogleClassJob).with(listing.id, "canceled")
    end
  end

  describe WalletPasses::Facts do
    it "reads the ticket as it is now" do
      facts = described_class.new(ticket)
      expect(facts.title).to eq(listing.display_title)
      expect(facts.code_url).to eq("http://example.com/tickets/v/#{ticket.code}")
      expect(facts.order_url).to eq("http://example.com/tickets/orders/#{order.token}")
      expect(facts.holder).to eq("Avery Buyer")
      expect(facts.type).to eq("General")
      expect(facts.state).to eq(:active)
      expect(facts.inactive_words).to be_nil
    end

    it "is inactive once refunded, voided, or moved" do
      ticket.update!(status: "refunded")
      expect([ described_class.new(ticket).state, described_class.new(ticket).inactive_words ]).to eq([ :inactive, "This ticket is no longer valid." ])
      ticket.update!(status: "exchanged")
      expect(described_class.new(ticket).inactive_words).to eq("This ticket was replaced. The new tickets came by email.")
    end
  end

  describe WalletPasses::Apple do
    it "says nothing while the certificate has more than 30 days, then warns, then says it ran out" do
      wallets
      expect(described_class.warning).to be_nil
      wallets(:apple)
      expect(described_class.warning).to be_nil
      expect(described_class.expires_at).to be_within(1.minute).of(1.year.from_now)

      wallets(:apple, "APPLE_WALLET_PASS_CERT" => WalletTestKeys.apple_certificate_ending(Time.utc(2027, 3, 10, 12)).to_pem)
      expect(described_class.warning(Time.utc(2027, 2, 1))).to be_nil
      expect(described_class.warning(Time.utc(2027, 2, 20))).to start_with("The Apple Wallet pass certificate runs out on March 10, 2027.")
      expect(described_class.warning(Time.utc(2027, 3, 11))).to start_with("The Apple Wallet pass certificate ran out on March 10, 2027.")

      wallets(:apple, "APPLE_WALLET_PASS_CERT" => "not a certificate")
      expect(described_class.warning).to include("can't be read")
    end
  end
end
