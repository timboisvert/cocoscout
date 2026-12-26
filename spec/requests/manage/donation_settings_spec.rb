# frozen_string_literal: true

require "rails_helper"

# Donations are set the way fees, comps, and refunds are (Tim, 2026-12-08:
# "Make this configurable at the box office level like other similar things
# are"): once in Ticketing settings → Donations, with a production able to
# use its own, and a date its own again.
RSpec.describe "Donation settings", type: :request do
  let(:password) { "Password123!" }
  let(:owner) { create(:user, password: password) }
  let!(:org) { create(:organization, :pro, owner: owner, name: "Lakeview Repertory") }
  let!(:owner_role) { create(:organization_role, :manager, user: owner, organization: org) }
  let!(:production) { create(:production, organization: org, name: "Carols in the Park") }
  let(:listing) { create(:ticket_listing, organization: org, show: create(:show, production: production)) }
  let(:profile) { TicketingProfile.for(org) }

  before { post handle_signin_path, params: { email_address: owner.email_address, password: password } }

  def doc = Nokogiri::HTML(response.body)

  describe "for the box office" do
    it "is a section under Money, off until it is switched on" do
      get manage_ticketing_settings_section_path(section: "donations")
      expect(response).to have_http_status(:ok)
      expect(doc.at_css("nav[data-section-list]").css("a").map { |a| a.text.squish }).to include("Donations")
      expect(doc.at_css("#ticketing_profile_donations_enabled")["checked"]).to be_nil
      expect(doc.at_css("#ticketing_profile_donation_heading")["value"]).to eq("Support Lakeview Repertory")
      expect(doc.css("input[name='ticketing_profile[donation_amounts][]']").map { |i| i["value"] }).to eq([ "10", "20", "50", nil ])
    end

    it "saves the words, the amounts, covering the fees to the cent, and where a donation is requested" do
      patch manage_ticketing_settings_donations_path, params: { card: "donations", ticketing_profile: {
        donations_enabled: "1", donation_heading: "Keep the lights on", donation_message: "Every donation helps.",
        donation_amounts: [ "25", "5", "", "100" ], donation_cover_fees: "1", donation_cover_rounding: "cent",
        donations_at_checkout: "1", donations_at_door: "0", donation_page: "1" } }
      expect(response).to redirect_to(manage_ticketing_settings_section_path(section: "donations"))
      expect(flash[:notice]).to eq("Saved. A donation is requested at checkout and on your donation page.")
      expect(profile.reload).to have_attributes(donations_enabled: true, donation_heading: "Keep the lights on", donation_amounts: [ 500, 2500, 10_000 ],
                                                donation_cover_rounding: "cent", donations_at_door: false)

      settings = DonationSettings.for(listing)
      expect(settings).to be_at_checkout
      expect(settings).not_to be_at_door
      expect(settings.choices(2_000)[:covered].total_cents).to eq(2_142)
    end

    it "keeps its words when it is switched off" do
      profile.update!(donations_enabled: true, donation_heading: "Keep the lights on")
      patch manage_ticketing_settings_donations_path, params: { card: "donations", ticketing_profile: { donations_enabled: "0" } }
      expect(flash[:notice]).to eq("Saved. Nobody is requested to donate.")
      expect(profile.reload).to have_attributes(donations_enabled: false, donation_heading: "Keep the lights on")
    end

    it "shows what donors read from the organization's own answer, and sets nothing here" do
      get manage_ticketing_settings_section_path(section: "donations")
      quiet = doc.at_css("[data-settings-card='donation-tax']")
      expect(quiet.text.squish).to eq("A nonprofit's thank-you can carry what a donor needs for their taxes. Say that Lakeview Repertory is a nonprofit in Organization settings.")
      expect(quiet.at_css("a")["href"]).to eq(section_manage_organization_path(org, section: "nonprofit"))

      org.nonprofit_status.answer!(true, details: { kind: "c3" }, payer: { legal_name: "Lakeview Repertory Inc.", ein: "367104821" })
      get manage_ticketing_settings_section_path(section: "donations")
      card = doc.at_css("[data-settings-card='donation-tax']")
      expect(card.text.squish).to include("Donors read: Lakeview Repertory Inc. is a 501(c)(3) organization, EIN 36-7104821. No goods or services were provided in exchange for this donation.")
      expect(card.css("input")).to be_empty

      org.nonprofit_profile.update!(kind: "other")
      get manage_ticketing_settings_section_path(section: "donations")
      expect(doc.at_css("[data-settings-card='donation-tax']").text.squish).to include("The thank-you is sent without a tax sentence: donations to a nonprofit are not tax-deductible.")
    end
  end

  describe "for a production" do
    before { profile.update!(donations_enabled: true) }

    it "uses the box office's until it overrides them, with its own words or with none requested" do
      get manage_edit_production_ticketing_path(production, section: "donations")
      expect(response).to have_http_status(:ok)
      expect(doc.at_css("[data-override-line]").text.squish).to eq("Override your box office's donation settings for Carols in the Park")

      patch manage_update_production_ticketing_path(production, section: "donations"), params: { production_ticketing: {
        own_donations: "1", donation_mode: "request", donation_heading: "Tonight is our gift to the neighborhood",
        donation_amounts: [ "10", "20", "50", "" ], donation_cover_fees: "1", donation_cover_rounding: "dollar" } }
      expect(flash[:notice]).to eq("Saved. Carols in the Park has its own donation settings.")
      expect(DonationSettings.for(listing.reload)).to have_attributes(heading: "Tonight is our gift to the neighborhood", source: :production)

      patch manage_update_production_ticketing_path(production, section: "donations"), params: { production_ticketing: { own_donations: "1", donation_mode: "none" } }
      expect(flash[:notice]).to eq("Saved. No donation is requested on Carols in the Park.")
      expect(DonationSettings.for(TicketListing.find(listing.id))).not_to be_requested

      patch manage_update_production_ticketing_path(production, section: "donations"), params: { production_ticketing: { own_donations: "0" } }
      expect(flash[:notice]).to eq("Saved. Carols in the Park uses your box office's donation settings.")
      expect(DonationSettings.for(TicketListing.find(listing.id))).to be_requested
    end

    it "points to Ticketing settings while the box office requests none" do
      profile.update!(donations_enabled: false)
      get manage_edit_production_ticketing_path(production, section: "donations")
      expect(response.body).to include("Your box office does not request donations yet.", manage_ticketing_settings_section_path(section: "donations"))
    end
  end

  describe "for one date" do
    before { profile.update!(donations_enabled: true) }

    it "overrides the production for that date" do
      ProductionTicketing.for(production).update!(donation_mode: "none")
      get manage_edit_ticket_listing_path(listing, section: "donations")
      expect(response).to have_http_status(:ok)
      expect(doc.at_css("[data-override-line]").text.squish).to eq("Override Carols in the Park's donation settings for this date")

      patch manage_ticket_listing_path(listing, section: "donations"), params: { ticket_listing: {
        own_donations: "1", donation_mode: "request", donation_heading: "Closing night", donation_amounts: [ "15" ], donation_cover_fees: "0" } }
      expect(flash[:notice]).to eq("Saved. This date has its own donation settings.")
      settings = DonationSettings.for(TicketListing.find(listing.id))
      expect(settings).to have_attributes(heading: "Closing night", amounts: [ 1_500 ], source: :date)
      expect(settings).to be_requested
      expect(settings).not_to be_cover_fees
    end
  end
end
