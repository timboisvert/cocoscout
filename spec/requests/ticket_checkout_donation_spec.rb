# frozen_string_literal: true

require "rails_helper"

# The Donation box on the checkout page (Tim, 2026-12-08): the
# organization's words and amounts, a real "No donation today", and two fee
# buttons with neither chosen. On an order whose tickets cost $0.00 one
# choice comes first ("Yes, one choice first"); on an order with a price
# the box is an extra.
RSpec.describe "A donation at ticket checkout", type: :request do
  include ActiveJob::TestHelper

  let(:password) { "Password123!" }
  let(:owner) { create(:user, password: password) }
  let(:org) { create(:organization, :pro, name: "Lakeview Repertory", owner: owner) }
  let!(:owner_role) { create(:organization_role, :manager, user: owner, organization: org) }
  let!(:profile) do
    TicketingProfile.for(org).tap do |p|
      p.update!(enabled: true, slug: "lakeview-rep", donations_enabled: true, donation_heading: "Tonight is our gift to the neighborhood",
                donation_message: "If you can, help us do it again next year.")
    end
  end
  let(:production) { create(:production, organization: org, name: "Carols in the Park") }
  let(:listing) { TicketListing.create!(show: create(:show, production: production, date_and_time: 6.days.from_now.change(hour: 18)), status: "on_sale") }
  let!(:general) { listing.ticket_tiers.create!(name: "General", price_cents: 0, quantity: 300) }
  let!(:adult) { listing.ticket_tiers.create!(name: "Adult", price_cents: 2_500, quantity: 100) }

  def start(tier = general, count = 2)
    TicketCheckout.start!(listing: listing, quantities: { tier.id.to_s => count.to_s })
  end

  def doc = Nokogiri::HTML(response.body)
  def box = doc.at_css("[data-checkout-target='donation']")
  def choose(order, **body) = patch(tickets_checkout_donation_path(token: order.token), params: body, as: :json)

  def pay(order)
    travel 5.seconds do
      post tickets_checkout_pay_path(token: order.token), params: { buyer_name: "Dana Whitfield", buyer_email: "dana@example.com" }, as: :json
    end
  end

  describe "on tickets that cost $0.00" do
    it "shows the organization's words and amounts with nothing chosen, and waits for one choice" do
      order = start
      get tickets_checkout_path(token: order.token)
      expect(box["data-waiting"]).to eq(%(Choose a donation amount or "No donation today" above.))
      expect(box.at_css("h2").text).to eq("Tonight is our gift to the neighborhood")
      expect(box.css("button").map { |b| b.text.squish }).to include("$10", "$20", "$50", "Another amount", "No donation today")
      expect(box.at_css("[data-donation-state]")["data-donation-state"]).to eq("choose")

      pay(order)
      expect(response).to have_http_status(:unprocessable_content)
      expect(response.parsed_body["error"]).to eq(%(Choose a donation amount or "No donation today" first.))
      expect(order.reload).to be_pending
    end

    it %(gets the tickets after "No donation today", with no second question) do
      order = start
      choose(order, decline: true)
      expect(response.parsed_body).to include("total_cents" => 0, "donation_waiting" => "")
      expect(response.parsed_body["donation_html"]).to include("No donation today.", "Add a donation")

      pay(order)
      expect(response.parsed_body["redirect"]).to eq(tickets_order_path(token: order.token))
      expect(order.reload).to be_paid
      expect(org.ticket_donations).to be_empty
    end

    it "asks about the fees with two buttons, neither chosen, and shows what the organization receives each way" do
      order = start
      choose(order, amount: "20")
      body = response.parsed_body
      expect(body).to include("total_cents" => 2_000, "card_cents" => 2_000, "donation_waiting" => "Choose one of the two donation buttons above.")
      html = Nokogiri::HTML(body["donation_html"])
      expect(html.css("button[data-covered]").map { |b| [ b.text.squish, b["data-covered"] ] })
        .to eq([ [ "Give $20.00", "0" ], [ "Give $22.00 and cover the fees", "1" ] ])
      expect(html.text.squish).to include("With the fees covered, Lakeview Repertory receives $20.56. Without, $18.62.")
      expect(Nokogiri::HTML(body["summary_html"]).text.squish).to include("Donation $20.00", "Total $20.00")

      pay(order)
      expect(response.parsed_body["error"]).to eq("Choose one of the two donation buttons first.")

      choose(order, amount: "20", covered: true)
      body = response.parsed_body
      expect(body).to include("total_cents" => 2_200, "donation_waiting" => "")
      expect(body["donation_html"]).to include("Thank you.", "$22.00", "Change the amount")
      expect(Nokogiri::HTML(body["summary_html"]).text.squish).to include("Donation, fees covered $22.00")
      expect(org.ticket_donations.sole).to have_attributes(amount_cents: 2_000, total_cents: 2_200, fees_covered: true, fees_asked: false, org_net_cents: 2_056)
    end

    it "takes a typed amount in whole dollars, and starts over from Change the amount" do
      order = start
      choose(order, amount: "12.50")
      expect(response).to have_http_status(:unprocessable_content)
      expect(response.parsed_body["error"]).to eq("Enter a donation in whole dollars, from $1 to $10,000.")

      choose(order, amount: "35", covered: false)
      expect(org.ticket_donations.sole).to have_attributes(amount_cents: 3_500, total_cents: 3_500, fees_covered: false)
      choose(order, clear: true)
      expect(response.parsed_body).to include("total_cents" => 0, "donation_waiting" => %(Choose a donation amount or "No donation today" above.))
      expect(org.ticket_donations).to be_empty
    end

    it "skips the fee question when the organization doesn't let people cover the fees" do
      profile.update!(donation_cover_fees: false)
      order = start
      choose(order, amount: "10")
      expect(response.parsed_body).to include("total_cents" => 1_000, "donation_waiting" => "")
      expect(response.parsed_body["donation_html"]).to include("Thank you.")
    end
  end

  describe "on tickets with a price" do
    it "is an extra: nothing has to be chosen, and there is no \"No donation today\" to tap" do
      order = start(adult)
      get tickets_checkout_path(token: order.token)
      expect(box["data-waiting"]).to eq("")
      expect(box.css("button").map { |b| b.text.squish }).to include("$10", "Another amount")
      expect(box.css("button").map { |b| b.text.squish }).not_to include("No donation today")
    end

    it "adds the donation to the one payment and leaves the tickets' price and fees as they were" do
      order = start(adult)
      before = order.ticket_purchase.reload.total_cents
      choose(order, amount: "20", covered: false)
      expect(response.parsed_body["total_cents"]).to eq(before + 2_000)
      expect(order.reload.total_cents).to eq(before)
      expect(response.parsed_body["donation_html"]).to include("Change or remove")
    end
  end

  describe "while a campaign is requested at checkout (1.6)" do
    it "names the campaign the donation goes to, and nothing when no campaign runs" do
      order = start
      get tickets_checkout_path(token: order.token)
      expect(box.at_css("[data-donation-campaign]")).to be_nil

      org.nonprofit_status.answer!(true, by: owner, details: { kind: "c3" })
      org.donation_campaigns.create!(name: "New lighting rig", at_checkout: true)
      get tickets_checkout_path(token: order.token)
      expect(box.at_css("[data-donation-campaign]").text).to eq("Donations today go to New lighting rig.")

      choose(order, amount: "20", cover_fees: "no")
      expect(org.ticket_donations.sole.donation_campaign.name).to eq("New lighting rig")
      get tickets_checkout_path(token: order.token)
      expect(box.at_css("[data-donation-campaign]").text).to include("New lighting rig")
    end
  end

  describe "where no donation is requested" do
    it "shows no box when the box office has donations off, or checkout isn't one of its places" do
      profile.update!(donations_at_checkout: false)
      order = start
      get tickets_checkout_path(token: order.token)
      expect(box).to be_nil
      choose(order, amount: "20")
      expect(response).to have_http_status(:unprocessable_content)

      pay(order)
      expect(order.reload).to be_paid
    end
  end

  describe "after it is given" do
    let(:order) { start }
    let(:donation) { org.ticket_donations.sole }

    before do
      choose(order, amount: "20", covered: true)
      TicketPurchaseSettlement.settle!(order.ticket_purchase, payment_intent_id: "pi_given", amount_cents: 2_200)
      order.reload.update!(buyer_name: "Dana Whitfield", buyer_email: "dana@example.com")
      donation.update!(donor_name: "Dana Whitfield", donor_email: "dana@example.com")
    end

    it "is a line of its own on the buyer's order page and a block in the ticket email" do
      get tickets_order_path(token: order.token)
      expect(doc.at_css("[data-order-donation]").text.squish).to include("Your donation", "$22.00 to Lakeview Repertory", "Thank you.")

      html = TicketOrderMailer.confirmation(order).html_part.body.decoded
      expect(html).to include("Thank you for your donation of $22.00")
      expect(html).not_to include("501(c)(3)", "charged with your tickets")
    end

    it "lets a manager send the receipt again and refund the donation from the order's page" do
      post handle_signin_path, params: { email_address: owner.email_address, password: password }
      get manage_ticket_order_path(order.id)
      card = doc.at_css("[data-order-donation='#{donation.id}']")
      expect(card.css("dl > div").map { |row| [ row.at_css("dt").text, row.at_css("dd").text ] })
        .to eq([ [ "Donated", "$22.00" ], [ "CocoScout fee", "−$0.50" ], [ "Card processing", "−$0.94" ], [ "You keep", "$20.56" ] ])
      expect(card.text.squish).to include("The donor covered the fees")
      expect(card.text).to include("Resend the receipt", "Refund the donation")
      expect(response.body).not_to include("turbo_confirm", "data-turbo-confirm")

      expect { post manage_resend_ticket_donation_path(donation) }.to have_enqueued_mail(TicketDonationMailer, :thank_you)
      expect(flash[:notice]).to eq("The receipt was sent again to dana@example.com.")

      allow(Stripe::Refund).to receive(:create).and_return(double(id: "re_gift"))
      post manage_refund_ticket_donation_path(donation)
      expect(flash[:notice]).to eq("$22.00 was refunded to Dana Whitfield.")
      expect(donation.reload).to have_attributes(status: "refunded", refunded_cents: 2_200, refund_org_debit_cents: 2_150)
      expect(order.reload).to be_paid

      get manage_ticket_order_path(order.id)
      expect(doc.at_css("[data-order-donation='#{donation.id}']").text.squish).to include("Refunded to the donor−$22.00")
    end

    it "refuses a refund the organization's balance can't cover" do
      post handle_signin_path, params: { email_address: owner.email_address, password: password }
      OrgCashEntry.post!(organization: org, entry_type: "adjustment", amount_cents: -OrgCashEntry.balance_cents(org), source: org, description: "Paid out")
      expect(Stripe::Refund).not_to receive(:create)
      post manage_refund_ticket_donation_path(donation)
      expect(flash[:alert]).to eq("Your CocoScout balance has $0.00, not enough to refund $21.50. This donation's money was already spent or withdrawn.")
      expect(donation.reload.status).to eq("paid")
    end

    it "keeps another organization's managers out" do
      other_owner = create(:user, password: password)
      other = create(:organization, :pro, owner: other_owner)
      create(:organization_role, :manager, user: other_owner, organization: other)
      post handle_signin_path, params: { email_address: other_owner.email_address, password: password }
      post manage_refund_ticket_donation_path(donation)
      expect(response).to have_http_status(:not_found)
      expect(donation.reload.status).to eq("paid")
    end
  end
end
