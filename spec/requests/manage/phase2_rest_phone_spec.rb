# frozen_string_literal: true

require "rails_helper"

# V1.1 plan Phase 2, the rest: Reports and the talent pool on a phone.
RSpec.describe "Phase 2 pages on a phone", type: :request do
  let(:password) { "Password123!" }
  let(:owner) { create(:user, password: password) }
  let!(:org) { create(:organization, :pro, owner: owner) }
  let!(:owner_role) { create(:organization_role, :manager, user: owner, organization: org) }
  let!(:production) { create(:production, organization: org, name: "The Late Show") }

  before { post handle_signin_path, params: { email_address: owner.email_address, password: password } }

  describe "Reports" do
    it "draws each row as a card on a phone and keeps the table for sm up and print" do
      # A production is a row once one of its shows has its money worked out.
      create(:show_financials, show: create(:show, production: production))
      get manage_report_revenue_by_production_path
      expect(response).to have_http_status(:ok)
      doc = Nokogiri::HTML(response.body)
      cards = doc.at_css("[data-report-cards]")
      expect(cards["class"]).to include("sm:hidden", "print:hidden")
      card = cards.at_css("[data-report-card]")
      expect(card.text).to include("The Late Show")
      expect(card.css("dt").map(&:text)).to eq([ "Events", "Tickets", "Revenue" ])
      expect(cards.at_css("[data-report-total-card]")).to be_present
      expect(doc.at_css("[data-report-table]")["class"]).to include("max-sm:hidden", "print:block")
    end
  end

  describe "the talent pool" do
    let(:person) { create(:person, name: "Pool Pia") }

    before do
      org.people << person
      create(:talent_pool_membership, talent_pool: production.talent_pool, member: person)
    end

    it "is a page of its own on a phone, each person ending in one dot menu" do
      get manage_casting_pool_path(production.talent_pool)
      expect(response).to have_http_status(:ok)
      doc = Nokogiri::HTML(response.body)
      expect(doc.at_css("nav[aria-label='Talent pools']")["class"]).to include("hidden lg:block")
      row = doc.css("[data-controller='talent-pool'] [data-talent-pool-target='row']").first
      expect(row.text).to include("Pool Pia")
      expect(row.css("[aria-label='Actions for Pool Pia']").size).to eq(1)
      expect(doc.at_css("[data-people-picker='pool-picker']")).to be_present # Add is the shared People Picker
    end
  end
end
