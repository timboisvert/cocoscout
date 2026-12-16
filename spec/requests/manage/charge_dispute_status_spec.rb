# frozen_string_literal: true

require "rails_helper"

# Where a disputed charge stands (ChargeDispute; Tim, 2026-12-14: he answered
# a dispute at Stripe and Ticketing kept saying "Respond in Stripe", with no
# way to clear it). The notice is only there while a response is still
# needed: once one is sent the dispute is with the bank, and a lost one is
# over. The order's page says which. Stripe's dispute events keep the status,
# and an hourly pass asks Stripe about every dispute that isn't closed.
RSpec.describe "A disputed charge's status", type: :request do
  include ActiveJob::TestHelper
  include ActiveSupport::Testing::TimeHelpers

  let(:password) { "Password123!" }
  let(:owner) { create(:user, email_address: "owner@sg.example", password: password) }
  let(:org) { create(:organization, :pro, name: "Stars & Garters", owner: owner) }
  let(:listing) { create(:ticket_listing, organization: org) }
  let!(:tier) { listing.ticket_tiers.create!(name: "General", price_cents: 2_000) }
  let(:order) do
    TicketCheckout.start!(listing: listing, quantities: { tier.id.to_s => "2" }).tap do |o|
      o.update!(status: "paid", paid_at: 2.days.ago, stripe_payment_intent_id: "pi_tix", stripe_charge_id: "ch_tix")
    end
  end
  let(:due) { Time.utc(2027, 1, 23, 23, 59, 59) }

  before do
    TicketingProfile.for(org).update!(enabled: true)
    create(:organization_role, :manager, user: owner, organization: org)
    allow(Stripe::PaymentIntent).to receive(:retrieve)
      .and_return(Stripe::PaymentIntent.construct_from(id: "pi_tix", latest_charge: { balance_transaction: { fee: 220 } }))
    post handle_signin_path, params: { email_address: owner.email_address, password: password }
    get manage_path
  end

  def dispute(status, id: "dp_1", intent: "pi_tix")
    Stripe::Dispute.construct_from(id: id, payment_intent: intent, charge: "ch_tix", amount: order.total_cents, status: status,
                                   reason: "fraudulent", evidence_details: { due_by: due.to_i })
  end

  # Any of Stripe's dispute events, saying this is where it stands.
  def happens(status)
    perform_enqueued_jobs { TicketDispute.handle(dispute(status)) }
  end

  def notice
    get manage_ticketing_path
    Nokogiri::HTML(response.body).css("[data-alert-panel]").find { |panel| panel.text.include?("disputed") }
  end

  def order_panel
    get manage_ticket_order_path(order.id)
    Nokogiri::HTML(response.body).css("[data-alert-panel]").find { |panel| panel.text.include?("Disputed") }&.text&.squish
  end

  it "asks for a response until one is sent, then says the bank is reviewing it" do
    happens("needs_response")
    expect(ChargeDispute.sole).to have_attributes(source: order, organization: org, stripe_dispute_id: "dp_1", status: "needs_response",
                                                 reason: "fraudulent", amount_cents: order.total_cents, evidence_due_by: due)
    panel = notice
    expect(panel.text.squish).to include("1 disputed charge needs a response", "Respond in Stripe")
    expect(panel.at_css("a")["href"]).to eq(manage_ticket_order_path(order.id))
    expect(order_panel).to include("The buyer disputed this charge with their bank", "Respond to it in Stripe by January 23, 2027;")

    # The response is sent at Stripe: nothing moves, and nobody is asked again.
    expect { happens("under_review") }.not_to change { OrgCashEntry.where(source: order).sum(:amount_cents) }
    expect(ChargeDispute.sole.status).to eq("under_review")
    expect(notice).to be_nil
    expect(order_panel).to include("The bank is reviewing this dispute", "Your response was sent.", "If the dispute is won, the amount comes back; Stripe keeps its fee.")
    expect(order_panel).not_to include("Respond to it")
  end

  it "says a lost dispute is over, and takes a won one off the order" do
    happens("needs_response")
    happens("lost")
    expect(notice).to be_nil
    expect(order_panel).to include("The bank sided with the buyer", "were not returned to your balance")
    expect(TicketDispute.open?(order)).to be(true)

    happens("won")
    expect([ ChargeDispute.sole.status, TicketDispute.open?(order), order_panel ]).to eq([ "won", false, nil ])
  end

  it "counts the disputes that wait, and sends more than one to the orders" do
    happens("needs_response")
    other = TicketCheckout.start!(listing: listing, quantities: { tier.id.to_s => "1" })
    other.update!(status: "paid", paid_at: 1.day.ago, stripe_payment_intent_id: "pi_two", stripe_charge_id: "ch_two")
    perform_enqueued_jobs { TicketDispute.handle(dispute("needs_response", id: "dp_2", intent: "pi_two")) }

    panel = notice
    expect(panel.text.squish).to include("2 disputed charges need a response")
    expect(panel.at_css("a")["href"]).to eq(manage_ticket_orders_path)
  end

  # A bank's inquiry takes nothing from Stripe unless it becomes a dispute,
  # so it takes nothing from the organization either (2026-12-16).
  describe "a bank's inquiry" do
    # What's out of the balance for it, in the cash ledger and in the books.
    def taken
      [ OrgCashEntry.where(source: order, entry_type: "ticket_dispute").sum(:amount_cents),
        JournalLine.joins(:journal_entry, :ledger_account).where(journal_entries: { kind: "dispute" }, ledger_accounts: { key: "cocoscout_balance" }).sum(:amount_cents) ]
    end

    def all_of_it = [ -(order.total_cents + 1_500) ] * 2

    def subjects = ActionMailer::Base.deliveries.map(&:subject).uniq

    def stripe_says(status)
      allow(Stripe::Dispute).to receive(:retrieve).with("dp_1").and_return(dispute(status))
      perform_enqueued_jobs { ChargeDisputeRefreshJob.perform_now }
    end

    before { happens("warning_needs_response") }

    it "takes no money, and never says it did" do
      expect(taken).to eq([ 0, 0 ])
      expect(TicketDispute.open?(order)).to be(false)

      expect(subjects).to contain_exactly(a_string_starting_with("Bank inquiry: "))
      mail = ActionMailer::Base.deliveries.last
      expect(mail.html_part&.body&.to_s || mail.body.to_s).to include("no money has left your balance", "Respond in Stripe")

      get manage_ticketing_path
      panel = Nokogiri::HTML(response.body).css("[data-alert-panel]").find { |p| p.text.include?("inquiry") }
      expect(panel.text.squish).to include("1 bank inquiry needs a response", "No money has left your balance")
      expect(panel.at_css("a")["href"]).to eq(manage_ticket_order_path(order.id))
      expect(notice).to be_nil
    end

    it "says where it stands on the order, until it closes" do
      inquiry_panel = lambda do
        get manage_ticket_order_path(order.id)
        Nokogiri::HTML(response.body).css("[data-alert-panel]").find { |p| p.text.include?("inquiry") }&.text&.squish
      end
      expect(inquiry_panel.call).to include("no money has left your balance", "Respond to it in Stripe by January 23, 2027")
      expect(order_panel).to be_nil

      happens("warning_under_review")
      expect(inquiry_panel.call).to include("Your response was sent", "No money has left your balance")
      expect(taken).to eq([ 0, 0 ])

      happens("warning_closed")
      expect([ inquiry_panel.call, order_panel, taken ]).to eq([ nil, nil, [ 0, 0 ] ])
      expect(subjects.size).to eq(1)
    end

    it "takes the money once when an event says it became a dispute" do
      2.times { happens("needs_response") }
      expect(taken).to eq(all_of_it)
      expect(subjects).to contain_exactly(a_string_starting_with("Bank inquiry: "), a_string_starting_with("Disputed charge: "))
      expect(order_panel).to include("The amount and Stripe's $15 fee came out of your balance")

      happens("won")
      expect(taken).to eq([ -1_500, -1_500 ])
    end

    it "takes the money when the first word of the dispute is that it was lost, and asks for no response" do
      happens("lost")
      expect(taken).to eq(all_of_it)
      mail = ActionMailer::Base.deliveries.last
      expect(mail.subject).to start_with("Disputed charge: ")
      expect(mail.html_part&.body&.to_s || mail.body.to_s).not_to include("Respond in Stripe")
    end

    it "is followed by the hourly pass, into a dispute" do
      stripe_says("warning_needs_response")
      expect(taken).to eq([ 0, 0 ])

      stripe_says("needs_response")
      expect(taken).to eq(all_of_it)
      expect(subjects).to include(a_string_starting_with("Disputed charge: "))

      # Already taken: the next hour changes nothing, its day included.
      expect { stripe_says("needs_response") }.not_to change { OrgCashEntry.find_by(source: order, entry_type: "ticket_dispute").attributes }
    end

    it "is followed by the hourly pass, to its close" do
      stripe_says("warning_closed")
      expect([ taken, ChargeDispute.sole.status, subjects.size ]).to eq([ [ 0, 0 ], "warning_closed", 1 ])
    end

    it "gives back what an inquiry was charged before this, without saying a dispute was won" do
      TicketDispute.opened!(order, order.total_cents)
      ChargeDispute.delete_all
      stripe_says("warning_under_review")
      expect(taken).to eq([ 0, 0 ])
      expect(subjects).not_to include(a_string_starting_with("Dispute won"))
    end

    it "leaves another dispute's money out when the inquiry closes" do
      perform_enqueued_jobs { TicketDispute.handle(dispute("needs_response", id: "dp_2")) }
      stripe = { "dp_1" => "warning_under_review", "dp_2" => "needs_response" }
      allow(Stripe::Dispute).to receive(:retrieve) { |id| dispute(stripe[id], id: id) }
      ChargeDisputeRefreshJob.perform_now
      happens("warning_closed")
      expect(taken).to eq(all_of_it)
    end
  end

  it "takes nothing for a dispute Stripe prevented" do
    happens("prevented")
    expect([ TicketDispute.open?(order), notice, order_panel ]).to eq([ false, nil, nil ])
    expect(ActionMailer::Base.deliveries).to be_empty
  end

  # Stripe gives back a won dispute's amount and keeps its $15 fee
  # (2026-12-16), so the fee stays out of the organization's balance.
  describe "a won dispute's fee" do
    def out
      [ OrgCashEntry.where(source: order, entry_type: "ticket_dispute").sum(:amount_cents),
        JournalLine.joins(:journal_entry, :ledger_account).where(journal_entries: { kind: "dispute" }, ledger_accounts: { key: "cocoscout_balance" }).sum(:amount_cents) ]
    end

    it "stays out on the day it was taken, however many times the win is heard" do
      travel_to(40.days.ago) { happens("needs_response") }
      entry = OrgCashEntry.find_by(source: order, entry_type: "ticket_dispute")
      taken_at = entry.occurred_at

      2.times { happens("won") }
      expect(out).to eq([ -1_500, -1_500 ])
      expect(entry.reload).to have_attributes(occurred_at: taken_at, description: "Stripe's fee: disputed ticket charge #{order.code}")
      expect(JournalEntry.live.where(kind: "dispute").sole.entry_date).to eq(taken_at.to_date)
      expect(TicketDispute.open?(order)).to be(false)

      mails = ActionMailer::Base.deliveries.select { |m| m.subject.start_with?("Dispute won") }
      expect(mails.map(&:to).uniq.size).to eq(mails.size)
      expect(mails.first.subject).to end_with(ActiveSupport::NumberHelper.number_to_currency(order.total_cents / 100.0))
      expect(mails.first.html_part&.body&.to_s || mails.first.body.to_s).to include("The amount is back in your balance.", "keeps its $15 fee")
    end

    it "is taken when nothing was heard of the dispute before it was won" do
      happens("warning_needs_response")
      allow(Stripe::Dispute).to receive(:retrieve).with("dp_1").and_return(dispute("won"))
      ChargeDisputeRefreshJob.perform_now
      expect(out).to eq([ -1_500, -1_500 ])
    end
  end

  describe "the hourly pass" do
    it "finds a dispute from before statuses were kept, by the order's dispute id" do
      happens("needs_response")
      ChargeDispute.delete_all
      expect(notice.text).to include("1 disputed charge needs a response")

      allow(Stripe::Dispute).to receive(:retrieve).with("dp_1").and_return(dispute("under_review"))
      ChargeDisputeRefreshJob.perform_now
      expect(ChargeDispute.sole).to have_attributes(source: order, status: "under_review")
      expect(notice).to be_nil
    end

    it "finds one with no dispute id by its payment" do
      happens("needs_response")
      ChargeDispute.delete_all
      order.update_columns(stripe_dispute_id: nil)

      allow(Stripe::Dispute).to receive(:list).with(payment_intent: "pi_tix", limit: 1)
                                              .and_return(Stripe::ListObject.construct_from(data: [ dispute("lost").to_hash ]))
      allow(Stripe::Dispute).to receive(:retrieve)
      ChargeDisputeRefreshJob.perform_now
      expect(ChargeDispute.sole).to have_attributes(stripe_dispute_id: "dp_1", status: "lost")
      expect(Stripe::Dispute).not_to have_received(:retrieve)
    end

    it "brings a won dispute's money back when its event never arrived, and leaves closed ones alone" do
      happens("needs_response")
      allow(Stripe::Dispute).to receive(:retrieve).with("dp_1").and_return(dispute("won"))

      perform_enqueued_jobs { ChargeDisputeRefreshJob.perform_now }
      expect([ ChargeDispute.sole.status, TicketDispute.open?(order) ]).to eq([ "won", false ])
      expect(ActionMailer::Base.deliveries.map(&:subject)).to include(a_string_starting_with("Dispute won"))

      ChargeDisputeRefreshJob.perform_now
      expect(Stripe::Dispute).to have_received(:retrieve).once
    end

    it "carries on past a dispute Stripe can't be asked about" do
      happens("needs_response")
      allow(Stripe::Dispute).to receive(:retrieve).and_raise(Stripe::APIConnectionError.new("no connection"))

      expect { ChargeDisputeRefreshJob.perform_now }.not_to raise_error
      expect(ChargeDispute.sole.status).to eq("needs_response")
    end
  end
end
