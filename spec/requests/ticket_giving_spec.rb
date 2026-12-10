# frozen_string_literal: true

require "rails_helper"

# The donation page (Tim, 2026-12-08): /tickets/<org>/give, with no show
# and no ticket. An amount opens the donation's own checkout, where the fees
# are chosen with two buttons and the card is taken; given, the donor lands
# on a thank-you page and gets one email.
RSpec.describe "An organization's donation page", type: :request do
  include ActiveJob::TestHelper

  let(:org) { create(:organization, :pro, name: "Lakeview Repertory") }
  let!(:profile) do
    TicketingProfile.for(org).tap do |p|
      p.update!(enabled: true, slug: "lakeview-rep", donations_enabled: true,
                donation_message: "Every donation keeps our shows open to the whole neighborhood.")
    end
  end

  def doc = Nokogiri::HTML(response.body)

  def start(amount = "50")
    post tickets_give_path(org: "lakeview-rep"), params: { amount: amount }
    TicketPurchase.order(:id).last
  end

  it "shows the organization's words and amounts" do
    get tickets_give_path(org: "lakeview-rep")
    expect(response).to have_http_status(:ok)
    expect(doc.at_css("h1").text).to eq("Support Lakeview Repertory")
    expect(response.body).to include("Every donation keeps our shows open to the whole neighborhood.")
    expect(doc.css("button[name='amount']").map { |b| [ b.text.squish, b["value"] ] }).to eq([ [ "$10", "10" ], [ "$20", "20" ], [ "$50", "50" ] ])
    expect(doc.at_css("input[name='other_amount']")).to be_present
  end

  it "is not there while the donation page or donations are off, or the box office is closed" do
    profile.update!(donation_page: false)
    get tickets_give_path(org: "lakeview-rep")
    expect(response).to have_http_status(:not_found)

    profile.update!(donation_page: true, donations_enabled: false)
    get tickets_give_path(org: "lakeview-rep")
    expect(response).to have_http_status(:not_found)

    profile.update!(donations_enabled: true, enabled: false)
    get tickets_give_path(org: "lakeview-rep")
    expect(response).to have_http_status(:not_found)
  end

  it "opens a checkout with no show for the amount, and asks about the fees with two buttons" do
    purchase = start("50")
    expect(response).to redirect_to(tickets_donation_purchase_path(token: purchase.token))
    donation = purchase.ticket_donations.sole
    expect(donation).to have_attributes(channel: "page", amount_cents: 5_000, total_cents: 5_000, fees_asked: true, ticket_order_id: nil)

    get tickets_donation_purchase_path(token: purchase.token)
    expect(response).to have_http_status(:ok)
    expect(doc.at_css("[data-checkout-target='donation']")["data-waiting"]).to eq("Choose one of the two donation buttons above.")
    expect(doc.css("button[data-covered]").map { |b| b.text.squish }).to eq([ "Give $50.00", "Give $53.00 and cover the fees" ])
    expect(doc.at_css("input[name='buyer_phone']")).to be_nil
    expect(doc.css("button").map { |b| b.text.squish }).not_to include("No donation today")

    travel 5.seconds do
      post tickets_donation_purchase_pay_path(token: purchase.token), params: { buyer_name: "Priya Raman", buyer_email: "priya@example.com" }, as: :json
    end
    expect(response.parsed_body["error"]).to eq("Choose one of the two donation buttons first.")

    patch tickets_donation_purchase_donation_path(token: purchase.token), params: { amount: "50", covered: true }, as: :json
    body = response.parsed_body
    expect(body).to include("total_cents" => 5_300, "donation_waiting" => "")
    expect(Nokogiri::HTML(body["summary_html"]).text.squish).to include("Donation, fees covered $53.00", "Total $53.00")
    expect(Nokogiri::HTML(body["donation_html"]).at_css("a[href='#{tickets_give_path(org: 'lakeview-rep')}']").text.squish).to eq("Change the amount")
  end

  it "takes a typed amount, in whole dollars from $1 to $10,000" do
    post tickets_give_path(org: "lakeview-rep"), params: { other_amount: "75" }
    expect(TicketDonation.order(:id).last.amount_cents).to eq(7_500)

    post tickets_give_path(org: "lakeview-rep"), params: { other_amount: "0.50" }
    expect(response).to redirect_to(tickets_give_path(org: "lakeview-rep"))
    expect(flash[:alert]).to eq("Enter a donation in whole dollars, from $1 to $10,000.")
  end

  it "needs a name and an email for the receipt, then hands the card form its payment" do
    purchase = start("20")
    patch tickets_donation_purchase_donation_path(token: purchase.token), params: { amount: "20", covered: false }, as: :json

    travel 5.seconds do
      post tickets_donation_purchase_pay_path(token: purchase.token), params: { buyer_name: "", buyer_email: "priya@example.com" }, as: :json
      expect(response.parsed_body["error"]).to eq("Add your name and a valid email so we can send your receipt.")

      allow(Stripe::PaymentIntent).to receive(:create).and_return(double(id: "pi_give", client_secret: "pi_give_secret"))
      post tickets_donation_purchase_pay_path(token: purchase.token), params: { buyer_name: "Priya Raman", buyer_email: "Priya@Example.com" }, as: :json
    end
    expect(response.parsed_body).to eq("client_secret" => "pi_give_secret")
    expect(Stripe::PaymentIntent).to have_received(:create).with(hash_including(amount: 2_000, metadata: hash_including(type: "ticket_purchase", ticket_purchase_id: purchase.id)), anything)
    expect(purchase.ticket_donations.sole).to have_attributes(donor_name: "Priya Raman", donor_email: "priya@example.com")
  end

  it "lands on the thank-you page once it is given, with one email and the tax sentence only for a 501(c)(3)" do
    profile.update!(donation_tax_receipts: true)
    org.create_tax_setting!(legal_name: "Lakeview Repertory Inc.", ein: "367104821")
    purchase = start("20")
    patch tickets_donation_purchase_donation_path(token: purchase.token), params: { amount: "20", covered: true }, as: :json
    donation = purchase.ticket_donations.sole
    donation.update!(donor_name: "Priya Raman", donor_email: "priya@example.com")
    purchase.update!(stripe_payment_intent_id: "pi_give")
    allow(Stripe::PaymentIntent).to receive(:retrieve).with("pi_give").and_return(double(id: "pi_give", status: "succeeded", latest_charge: "ch_give", amount: 2_200))
    allow(Stripe::PaymentIntent).to receive(:retrieve).with(hash_including(id: "pi_give"))
                                                      .and_return(double(latest_charge: double(balance_transaction: double(fee: 94))))

    expect { get tickets_donation_purchase_done_path(token: purchase.token) }.to have_enqueued_mail(TicketDonationMailer, :thank_you).once
    expect(response).to redirect_to(tickets_donation_path(token: donation.token))
    expect(donation.reload).to have_attributes(status: "paid", total_cents: 2_200, org_net_cents: 2_056, stripe_fee_cents: 94)

    get tickets_donation_path(token: donation.token)
    text = doc.at_css("[data-donation-receipt='paid']").text.squish
    expect(text).to include("Thank you", "$22.00 to Lakeview Repertory", "A receipt is on its way to priya@example.com.")
    expect(text).to include("Lakeview Repertory Inc. is a 501(c)(3) organization, EIN 36-7104821. No goods or services were provided in exchange for this donation.")

    get tickets_donation_purchase_path(token: purchase.token)
    expect(response).to redirect_to(tickets_donation_path(token: donation.token))
  end

  it "has a Give button on the ticket page while the donation page is on" do
    get tickets_box_office_path(org: "lakeview-rep")
    expect(doc.at_css("a[href='#{tickets_give_path(org: 'lakeview-rep')}']").text.squish).to eq("Give")

    profile.update!(donation_page: false)
    get tickets_box_office_path(org: "lakeview-rep")
    expect(response.body).not_to include(tickets_give_path(org: "lakeview-rep"))
  end

  it "gives a manager its address, its code, and a sign to print" do
    password = "Password123!"
    owner = create(:user, password: password)
    create(:organization_role, :manager, user: owner, organization: org)
    post handle_signin_path, params: { email_address: owner.email_address, password: password }

    get manage_ticketing_settings_section_path(section: "donations")
    address = doc.at_css("[data-donation-page-address]")
    expect(address.to_html).to include(tickets_give_url(org: "lakeview-rep"), manage_ticket_donation_sign_path)

    get manage_ticket_donation_sign_path
    expect(response).to have_http_status(:ok)
    sign = doc.at_css("[data-donation-sign]")
    expect(sign.text.squish).to include("Support Lakeview Repertory", "Scan the code with your phone's camera.", "/tickets/lakeview-rep/give")
    expect(sign.at_css("svg")).to be_present

    profile.update!(donation_page: false)
    get manage_ticket_donation_sign_path
    expect(response).to redirect_to(manage_ticketing_settings_section_path(section: "donations"))
  end

  it "keeps a ticket checkout's purchase out of the donation checkout" do
    listing = create(:ticket_listing, organization: org)
    tier = listing.ticket_tiers.create!(name: "General", price_cents: 0, quantity: 10)
    order = TicketCheckout.start!(listing: listing, quantities: { tier.id.to_s => "1" })
    get tickets_donation_purchase_path(token: order.ticket_purchase.token)
    expect(response).to have_http_status(:not_found)
  end
end
