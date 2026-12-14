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

  def happens(type, status)
    perform_enqueued_jobs { TicketDispute.handle(dispute(status), type) }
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
    happens("charge.dispute.created", "needs_response")
    expect(ChargeDispute.sole).to have_attributes(source: order, organization: org, stripe_dispute_id: "dp_1", status: "needs_response",
                                                 reason: "fraudulent", amount_cents: order.total_cents, evidence_due_by: due)
    panel = notice
    expect(panel.text.squish).to include("1 disputed charge needs a response", "Respond in Stripe")
    expect(panel.at_css("a")["href"]).to eq(manage_ticket_order_path(order.id))
    expect(order_panel).to include("The buyer disputed this charge with their bank", "Respond to it in Stripe by January 23, 2027;")

    # The response is sent at Stripe: nothing moves, and nobody is asked again.
    expect { happens("charge.dispute.updated", "under_review") }.not_to change { OrgCashEntry.where(source: order).sum(:amount_cents) }
    expect(ChargeDispute.sole.status).to eq("under_review")
    expect(notice).to be_nil
    expect(order_panel).to include("The bank is reviewing this dispute", "Your response was sent.", "both come back if the dispute is won")
    expect(order_panel).not_to include("Respond to it")
  end

  it "says a lost dispute is over, and takes a won one off the order" do
    happens("charge.dispute.created", "needs_response")
    happens("charge.dispute.closed", "lost")
    expect(notice).to be_nil
    expect(order_panel).to include("The bank sided with the buyer", "were not returned to your balance")
    expect(TicketDispute.open?(order)).to be(true)

    happens("charge.dispute.closed", "won")
    expect([ ChargeDispute.sole.status, TicketDispute.open?(order), order_panel ]).to eq([ "won", false, nil ])
  end

  it "counts the disputes that wait, and sends more than one to the orders" do
    happens("charge.dispute.created", "needs_response")
    other = TicketCheckout.start!(listing: listing, quantities: { tier.id.to_s => "1" })
    other.update!(status: "paid", paid_at: 1.day.ago, stripe_payment_intent_id: "pi_two", stripe_charge_id: "ch_two")
    perform_enqueued_jobs { TicketDispute.handle(dispute("needs_response", id: "dp_2", intent: "pi_two"), "charge.dispute.created") }

    panel = notice
    expect(panel.text.squish).to include("2 disputed charges need a response")
    expect(panel.at_css("a")["href"]).to eq(manage_ticket_orders_path)
  end

  describe "the hourly pass" do
    it "finds a dispute from before statuses were kept, by the order's dispute id" do
      happens("charge.dispute.created", "needs_response")
      ChargeDispute.delete_all
      expect(notice.text).to include("1 disputed charge needs a response")

      allow(Stripe::Dispute).to receive(:retrieve).with("dp_1").and_return(dispute("under_review"))
      ChargeDisputeRefreshJob.perform_now
      expect(ChargeDispute.sole).to have_attributes(source: order, status: "under_review")
      expect(notice).to be_nil
    end

    it "finds one with no dispute id by its payment" do
      happens("charge.dispute.created", "needs_response")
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
      happens("charge.dispute.created", "needs_response")
      allow(Stripe::Dispute).to receive(:retrieve).with("dp_1").and_return(dispute("won"))

      perform_enqueued_jobs { ChargeDisputeRefreshJob.perform_now }
      expect([ ChargeDispute.sole.status, TicketDispute.open?(order) ]).to eq([ "won", false ])
      expect(ActionMailer::Base.deliveries.map(&:subject)).to include(a_string_starting_with("Dispute won"))

      ChargeDisputeRefreshJob.perform_now
      expect(Stripe::Dispute).to have_received(:retrieve).once
    end

    it "carries on past a dispute Stripe can't be asked about" do
      happens("charge.dispute.created", "needs_response")
      allow(Stripe::Dispute).to receive(:retrieve).and_raise(Stripe::APIConnectionError.new("no connection"))

      expect { ChargeDisputeRefreshJob.perform_now }.not_to raise_error
      expect(ChargeDispute.sole.status).to eq("needs_response")
    end
  end
end
