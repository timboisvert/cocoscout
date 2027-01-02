# frozen_string_literal: true

require "rails_helper"

# 1.7, §4: a donor sees the thank-you before giving, and can skip it so the
# whole donation may be deducted. Skipped, nothing is issued.
RSpec.describe "A donor's thank-you at checkout", type: :request do
  include ActiveJob::TestHelper

  let(:org) { create(:organization, :pro, name: "Stars & Garters") }
  let!(:profile) { TicketingProfile.for(org).tap { |p| p.update!(enabled: true, slug: "starsandgarters", donations_enabled: true, donation_thanks_enabled: true) } }
  let!(:thank_you) { org.donation_thank_yous.create!(floor_cents: 10_000, amount_cents: 2_500) }
  let(:intents) { [] }

  before do
    allow(Stripe::PaymentIntent).to receive(:create) do |params, _options|
      intents << params
      Stripe::PaymentIntent.construct_from(id: "pi_#{intents.size}", client_secret: "secret", amount: params[:amount], status: "succeeded",
                                           latest_charge: { id: "ch_1", balance_transaction: { fee: 100 } })
    end
    allow(Stripe::PaymentIntent).to receive(:retrieve) do |arg|
      id = arg.is_a?(Hash) ? arg[:id] : arg
      Stripe::PaymentIntent.construct_from(id: id, amount: intents.last[:amount], status: "succeeded", latest_charge: { id: "ch_1", balance_transaction: { fee: 100 } })
    end
  end

  def give!(dollars, extra = {})
    post tickets_give_path(org: "starsandgarters"), params: { amount: dollars.to_s }
    purchase = TicketPurchase.order(:id).last
    patch tickets_donation_purchase_donation_path(token: purchase.token), params: { amount: dollars.to_s, covered: false }, as: :json
    get tickets_donation_purchase_path(token: purchase.token)
    page = response.body
    purchase.update_columns(created_at: 10.seconds.ago)
    post tickets_donation_purchase_pay_path(token: purchase.token), params: { buyer_name: "Maya Ellis", buyer_email: "maya.ellis@example.com" }.merge(extra), as: :json
    perform_enqueued_jobs { get tickets_donation_purchase_done_path(token: purchase.token) }
    [ purchase.ticket_donations.first.reload, page ]
  end

  it "names the thank-you with an unchecked box to skip it, and issues it when the box is left alone" do
    donation, page = give!(100)
    box = Nokogiri::HTML(page).at_css("[data-donation-thank-you]")
    expect(box.text.squish).to include("Your thank-you: a $25 gift certificate, emailed to you with your receipt.", "Skip the thank-you")
    expect(box.at_css("input[type=checkbox][checked]")).to be_nil
    expect(donation).to have_attributes(status: "paid", thank_you_declined: false, thank_you_value_cents: 2_500)
    expect(org.ticket_gift_certificates.where(origin: "donation").count).to eq(1)
  end

  it "issues nothing when the donor skips it" do
    donation, = give!(100, skip_thank_you: "1")
    expect(donation).to have_attributes(status: "paid", thank_you_declined: true, thank_you_value_cents: 0)
    expect(org.ticket_gift_certificates.where(origin: "donation")).to be_empty
  end

  it "shows nothing for a donation too small for a thank-you" do
    _, page = give!(20)
    expect(page).not_to include("Your thank-you")
  end
end
