# frozen_string_literal: true

require "rails_helper"

# The two roles a nonprofit can give (1.6): Fundraising runs Donations
# without the rest of Ticketing or Money, and a Board member reads the money
# and changes nothing.
RSpec.describe "A nonprofit's two roles", type: :request do
  let(:password) { "Password123!" }
  let(:owner) { create(:user) }
  let(:org) { create(:organization, :pro, owner: owner, books_categories_set_up_at: Time.current, created_at: 2.years.ago) }
  let!(:production) { create(:production, organization: org) }

  def member!(role)
    user = create(:user, password: password)
    create(:organization_role, user: user, organization: org, company_role: "viewer").apply_access!(roles: [ role ])
    post handle_signin_path, params: { email_address: user.email_address, password: password }
    get manage_path
    user
  end

  before do
    TicketingProfile.for(org).update!(enabled: true, donations_enabled: true)
    org.nonprofit_status.answer!(true, by: owner, details: { kind: "c3" }, payer: { legal_name: "Riverside Players, Inc.", ein: "364471902" })
  end

  describe "Fundraising" do
    it "opens Donations, campaigns, letters, and Funds, with Donations in the side list" do
      member!("fundraising")
      expect(response.body).to include(manage_ticket_donations_path)

      [ manage_ticket_donations_path, manage_donation_campaigns_path, manage_donation_letters_path, manage_money_funds_path ].each do |path|
        get path
        expect(response).to have_http_status(:ok), "#{path} gave #{response.status}"
      end
    end

    it "creates a campaign and records a donation" do
      member!("fundraising")
      post manage_donation_campaigns_path, params: { campaign: { name: "New lighting rig", goal: "30000" } }
      expect(org.donation_campaigns.pluck(:name)).to eq([ "New lighting rig" ])

      post manage_record_ticket_donation_path, params: { donation: { how: "check", amount: "250", donor_name: "Devon Whitlock", received_on: Date.current.to_s } }
      expect(org.ticket_donations.count).to eq(1)
    end

    it "opens nothing else in Ticketing or Money, and changes no fund" do
      member!("fundraising")
      [ manage_ticketing_path, manage_money_books_path, manage_money_board_path, manage_ticket_tax_exemption_path ].each do |path|
        get path
        expect(response).not_to have_http_status(:ok), "#{path} opened"
      end

      post manage_money_funds_path, params: { fund: { name: "Scholarships", kind: "donor" } }
      expect(org.funds.where(name: "Scholarships")).to be_empty
    end
  end

  describe "Board member" do
    it "reads Books, the board's page, Donations, and Reports" do
      member!("board_member")
      [ manage_money_books_path, manage_money_board_path, manage_money_board_packet_path, manage_money_funds_path, manage_ticket_donations_path ].each do |path|
        get path
        expect(response).to have_http_status(:ok), "#{path} gave #{response.status}"
      end
    end

    it "changes nothing" do
      member!("board_member")
      post manage_donation_campaigns_path, params: { campaign: { name: "New lighting rig" } }
      expect(org.donation_campaigns).to be_empty

      patch manage_money_board_path, params: { pages: [ "cash" ] }
      expect(BoardPacket.chosen(Organization.find(org.id))).to eq(BoardPacket::KEYS)

      post manage_money_board_email_path, params: { month: BoardPacket.default_month.strftime("%Y-%m") }
      expect(ActionMailer::Base.deliveries).to be_empty
    end
  end

  it "offers neither role to an organization that is not a nonprofit" do
    org.nonprofit_status.answer!(false, by: owner)
    expect(OrganizationAccess.role_keys_for(Organization.find(org.id))).not_to include("board_member", "fundraising")
  end
end
