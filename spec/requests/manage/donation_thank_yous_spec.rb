# frozen_string_literal: true

require "rails_helper"

# Thank-yous for donors (the 1.7 plan, section 4), on Ticketing settings →
# Donations: a gift certificate by the size of the donation, enabled with
# the Donations form, each added and changed in a window and removed from
# its dot menu.
RSpec.describe "Thank-yous for donors", type: :request do
  let(:password) { "Password123!" }
  let(:manager) { create(:user, password: password) }
  let(:org) { create(:organization, :pro, name: "Stars & Garters", owner: manager) }
  let(:profile) { TicketingProfile.for(org) }

  before do
    profile.update!(enabled: true, donations_enabled: true)
    create(:organization_role, :manager, user: manager, organization: org)
    post handle_signin_path, params: { email_address: manager.email_address, password: password }
    get manage_path
  end

  def card = Nokogiri::HTML(response.body).at_css("[data-settings-card='donation-thanks']")

  it "starts with none, and adds one in an amount and one in tickets" do
    get manage_ticketing_settings_section_path(section: "donations")
    expect(card.text.squish).to include("Thank-yous for donors", "A gift certificate for a donor, by the size of the donation.",
                                        "Thank donors with a gift certificate", "No thank-yous yet.", "Add a thank-you")

    post manage_donation_thank_yous_path, params: { floor: "100", worth: "amount", amount: "10.00" }
    expect(response).to redirect_to(manage_ticketing_settings_section_path(section: "donations"))
    post manage_donation_thank_yous_path, params: { floor: "$250.00", worth: "tickets", tickets: "2" }
    expect(org.donation_thank_yous.by_floor.map { |t| [ t.floor_cents, t.amount_cents, t.tickets_count ] }).to eq([ [ 10_000, 1_000, nil ], [ 25_000, 0, 2 ] ])

    # With nothing on sale yet, tickets have no price to state.
    get manage_ticketing_settings_section_path(section: "donations")
    expect(card.css("[data-donation-thank-yous] li").last.text.squish).to include("Worth the price of your tickets on the day of the donation. It never expires.")
    expect(card.at_css("[data-donation-thanks-receipt]").text.squish).to include("You received a $10.00 gift certificate worth $10.00 in return, so $90.00 of your donation may be tax-deductible.")

    listing = create(:ticket_listing, organization: org, show: create(:show, production: create(:production, organization: org), date_and_time: 10.days.from_now))
    listing.ticket_tiers.create!(name: "General", price_cents: 2_200, quantity: 50)
    get manage_ticketing_settings_section_path(section: "donations")
    rows = card.css("[data-donation-thank-yous] li").map { |li| li.text.squish }
    expect(rows.first).to include("$100.00 or more", "A $10.00 gift certificate", "Good for any show. It never expires.")
    expect(rows.last).to include("$250.00 or more", "Two tickets to any show", "Worth $44.00 at today's prices. It never expires.")
    expect(card.at_css("[data-donation-thanks-receipt]").text.squish)
      .to include("What the receipt says", "Thank you for your donation of $250.00. You received two tickets worth $44.00 in return, so $206.00 of your donation may be tax-deductible.")
    # Each row ends in one dot menu, with its windows outside the Donations form.
    expect(response.body).to include("Change this thank-you", "Remove this thank-you?", "Donors who already received it keep their gift certificates.")
  end

  it "enables them with the Donations form, changes one, and removes one" do
    thank_you = org.donation_thank_yous.create!(floor_cents: 10_000, amount_cents: 1_000)
    patch manage_ticketing_settings_donations_path, params: { ticketing_profile: { donations_enabled: "1", donation_thanks_enabled: "1" } }
    expect(profile.reload.donation_thanks_enabled?).to be(true)
    expect(DonationThanks.enabled?(org)).to be(true)

    patch manage_donation_thank_you_path(thank_you), params: { floor: "150", worth: "tickets", tickets: "1" }
    expect(thank_you.reload).to have_attributes(floor_cents: 15_000, amount_cents: 0, tickets_count: 1)

    delete manage_donation_thank_you_path(thank_you)
    expect(flash[:notice]).to eq("Removed. Donors who already received this thank-you keep their gift certificates.")
    expect(org.donation_thank_yous.count).to eq(0)
    expect(DonationThanks.enabled?(org)).to be(false)
  end

  it "says what's wrong: worth as much as the donation, or a second one for the same amount" do
    post manage_donation_thank_yous_path, params: { floor: "50", worth: "amount", amount: "50" }
    expect(flash[:alert]).to eq("A thank-you has to be worth less than the donation it's for.")
    org.donation_thank_yous.create!(floor_cents: 10_000, amount_cents: 1_000)
    post manage_donation_thank_yous_path, params: { floor: "100", worth: "amount", amount: "5" }
    expect(flash[:alert]).to include("already has a thank-you")
    expect(org.donation_thank_yous.count).to eq(1)
  end

  it "keeps another organization's thank-you out of reach" do
    other = create(:organization, :pro).donation_thank_yous.create!(floor_cents: 10_000, amount_cents: 1_000)
    delete manage_donation_thank_you_path(other)
    expect(response).to have_http_status(:not_found)
    expect(other.reload).to be_present
  end
end
