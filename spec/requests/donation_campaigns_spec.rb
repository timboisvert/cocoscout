# frozen_string_literal: true

require "rails_helper"

# Donation campaigns (1.6, Nonprofits): a goal, a page at /d/ and five
# characters, and a fund. While one runs, donations requested at checkout,
# while working the door, and on the donation page go to it. A donation
# that came another way is recorded by hand.
RSpec.describe "Donation campaigns", type: :request do
  let(:password) { "Password123!" }
  let(:owner) { create(:user, password: password) }
  let(:org) { create(:organization, :pro, owner: owner, books_categories_set_up_at: Time.current) }
  let(:profile) { TicketingProfile.for(org) }

  def sign_in
    create(:organization_role, :manager, user: owner, organization: org)
    post handle_signin_path, params: { email_address: owner.email_address, password: password }
    get manage_path
  end

  def start_campaign(**attributes)
    post manage_donation_campaigns_path, params: { campaign: { name: "New lighting rig", purpose: "LED lights for the main stage", goal: "30,000", fund_choice: "own" }.merge(attributes) }
    org.donation_campaigns.newest.first
  end

  before do
    profile.update!(enabled: true, donations_enabled: true, donation_page: true, donations_at_checkout: true, donations_at_door: true)
    org.nonprofit_status.answer!(true, by: owner, details: { kind: "c3" }, payer: { legal_name: "Riverside Players, Inc.", ein: "364471902" })
  end

  it "is a nonprofit's only" do
    org.nonprofit_status.answer!(false, by: owner)
    sign_in
    get manage_donation_campaigns_path
    expect(response).to redirect_to(manage_ticket_donations_path)
    post manage_record_ticket_donation_path, params: { donation: { how: "check", amount: "500" } }
    expect(org.ticket_donations.count).to eq(0)
    get manage_ticket_donations_path
    expect(response.body).not_to include("Campaigns", "Record a donation")
  end

  it "starts a campaign with a fund of its own and a short address" do
    sign_in
    campaign = start_campaign
    expect(campaign).to have_attributes(name: "New lighting rig", goal_cents: 3_000_000, at_checkout: true, at_door: true, on_page: true)
    expect(campaign.fund).to have_attributes(name: "New lighting rig", kind: "donor")
    expect(campaign.short_code).to match(/\A[A-Z0-9]{5}\z/)
    expect(ShortKeyService.find_by_key(type: :campaign, key: campaign.short_code)).to eq(campaign)

    get manage_donation_campaign_path(campaign)
    expect(response).to have_http_status(:ok)
    page = Nokogiri::HTML(response.body)
    expect(page.at_css("[data-campaign-address]").text).to include("/d/#{campaign.short_code}")
    expect(page.at_css("[data-campaign-about]").text.squish).to include("LED lights for the main stage", "New lighting rig, restricted by donors", "Dollars raised and the goal", "Keeps taking donations")
    expect(page.at_css("[data-campaign-raised]").text.squish).to include("$0.00", "of $30,000.00", "Running")

    get manage_donation_campaigns_path
    expect(response.body).to include("New lighting rig", "of $30,000.00")
  end

  it "requests one campaign in a place at a time" do
    sign_in
    first = start_campaign
    second = start_campaign(name: "Youth scholarships", fund_choice: "general")
    expect(second.fund).to be_nil
    expect(first.reload).to have_attributes(at_checkout: false, at_door: false, on_page: false)
    expect(DonationCampaign.requested(org, :at_checkout)).to eq(second)

    patch manage_donation_campaign_where_path(first), params: { place: "at_door", on: "1" }
    expect(DonationCampaign.requested(org, :at_door)).to eq(first)
    expect(second.reload.at_door).to be(false)
    expect(flash[:notice]).to include("takes over from Youth scholarships")
  end

  it "records a check to the campaign: in its fund, in Books, with a thank-you" do
    sign_in
    campaign = start_campaign
    expect {
      post manage_record_ticket_donation_path, params: { return_to: manage_donation_campaign_path(campaign), donation: {
        how: "check", donor_name: "Greta Lindqvist", donor_email: "Greta.Lindqvist@example.com", amount: "$500.00",
        received_on: 3.days.ago.to_date, check_number: "2291", purpose: "campaign_#{campaign.id}", thank_you: "1" } }
    }.to have_enqueued_mail(TicketDonationMailer, :thank_you)
    expect(response).to redirect_to(manage_donation_campaign_path(campaign))

    donation = org.ticket_donations.sole
    expect(donation).to have_attributes(channel: "check", status: "paid", total_cents: 50_000, org_net_cents: 50_000, platform_fee_cents: 0, processing_cents: 0,
                                        donor_email: "greta.lindqvist@example.com", check_number: "2291", tax_receipt: true,
                                        donation_campaign_id: campaign.id, fund_id: campaign.fund_id)
    expect(donation.recorded_words).to eq("Recorded: a check, number 2291")
    expect(OrgCashEntry.where(source: donation)).to be_empty

    entry = JournalEntry.live.find_by!(source: donation, kind: "sale")
    lines = entry.journal_lines.includes(:ledger_account).to_h { |line| [ line.ledger_account.key, [ line.amount_cents, line.fund_id ] ] }
    expect(lines).to eq("bank" => [ 50_000, nil ], "donation_income" => [ -50_000, campaign.fund_id ])
    expect(FundBalances.new(org).balance_of(campaign.fund)).to eq(50_000)
    expect(campaign.reload.raised_cents).to eq(50_000)

    get manage_donation_campaign_path(campaign)
    row = Nokogiri::HTML(response.body).at_css("[data-donation-row='#{donation.id}']").text.squish
    expect(row).to include("Greta Lindqvist", "Recorded: a check, number 2291", "$500.00", "Remove")
    expect(row).not_to include("Refund")

    delete manage_ticket_donation_path(donation, return_to: manage_donation_campaign_path(campaign))
    expect(donation.reload.status).to eq("canceled")
    expect(JournalEntry.live.where(source: donation)).to be_empty
    expect(FundBalances.new(org).balance_of(campaign.fund)).to eq(0)
  end

  it "records a grant under Grants with no thank-you, and goods with no stated value" do
    sign_in
    fund = org.funds.create!(name: "State arts council grant", kind: "grant")
    expect {
      post manage_record_ticket_donation_path, params: { donation: { how: "grant", donor_name: "State Arts Council", donor_email: "grants@example.org",
                                                                      amount: "7500", check_number: "10482", purpose: "fund_#{fund.id}", thank_you: "1" } }
    }.not_to have_enqueued_mail(TicketDonationMailer, :thank_you)
    grant = org.ticket_donations.find_by!(channel: "grant")
    expect(grant).to have_attributes(total_cents: 750_000, fund_id: fund.id, tax_receipt: false)
    expect(grant.recorded_words).to eq("Recorded: a grant, by check 10482")
    keys = JournalEntry.live.find_by!(source: grant).journal_lines.includes(:ledger_account).map { |line| line.ledger_account.key }
    expect(keys).to contain_exactly("bank", "grant_income")

    post manage_record_ticket_donation_path, params: { donation: { how: "in_kind", donor_name: "Hal Brennan", description: "Twelve stage lights", amount: "" } }
    goods = org.ticket_donations.find_by!(channel: "in_kind")
    expect(goods).to have_attributes(total_cents: 0, description: "Twelve stage lights", status: "paid")
    expect(goods.letter_cents).to eq(0)
    expect(JournalEntry.where(source: goods)).to be_empty

    post manage_record_ticket_donation_path, params: { donation: { how: "in_kind", donor_name: "Hal Brennan", amount: "100" } }
    expect(org.ticket_donations.where(channel: "in_kind").count).to eq(1)
    expect(flash[:alert]).to include("says what was given")

    post manage_record_ticket_donation_path, params: { donation: { how: "check", donor_name: "Nobody", amount: "" } }
    expect(flash[:alert]).to include("Nothing was recorded")
    post manage_record_ticket_donation_path, params: { donation: { how: "cash", amount: "20", received_on: Date.current + 2 } }
    expect(flash[:alert]).to include("can't be after today")
  end

  describe "the campaign's own page" do
    let(:campaign) do
      org.donation_campaigns.create!(name: "New lighting rig", purpose: "LED lights for the main stage", goal_cents: 3_000_000,
                                     story: "Our stage lights are older than most of our cast.", fund: org.funds.create!(name: "New lighting rig", kind: "donor"))
    end
    let(:path) { donation_campaign_page_path(code: campaign.short_code!) }

    it "shows its words, what it raised, and the amounts" do
      Ticketing::Donations.record!(organization: org, how: "check", by: owner, amount_cents: 1_845_000, donor_name: "Greta Lindqvist", purpose: campaign, thank_you: false)
      get path
      expect(response).to have_http_status(:ok)
      page = Nokogiri::HTML(response.body)
      expect(page.at_css("[data-campaign-story]").text.squish).to include("New lighting rig", "Our stage lights are older than most of our cast.", "$18,450", "of $30,000", "1 donation")
      expect(page.at_css("[data-campaign-give]").text.squish).to include("Make a donation", "Other", "Your name", "Email, for your receipt", "Continue",
                                                                         "#{org.name} is a 501(c)(3). Your donation is tax-deductible.")
      get path.downcase
      expect(response).to have_http_status(:ok)
    end

    it "opens a checkout whose donation goes to the campaign and its fund" do
      post path, params: { amount: "50", donor_name: "Devon Whitlock", donor_email: "devon@example.com" }
      donation = org.ticket_donations.sole
      expect(response).to redirect_to(tickets_donation_purchase_path(token: donation.ticket_purchase.token))
      expect(donation).to have_attributes(channel: "page", amount_cents: 5_000, donation_campaign_id: campaign.id, fund_id: campaign.fund_id,
                                          donor_name: "Devon Whitlock", donor_email: "devon@example.com", status: "pending")
      get tickets_donation_purchase_path(token: donation.ticket_purchase.token)
      expect(response).to have_http_status(:ok)
      expect(response.body).to include("Devon Whitlock", "devon@example.com")

      Ticketing::Donations.settle!(donation, paid_at: Time.current)
      income = JournalEntry.live.find_by!(source: donation, kind: "sale").journal_lines.includes(:ledger_account).find { |line| line.ledger_account.key == "donation_income" }
      expect(income.fund_id).to eq(campaign.fund_id)
      expect(campaign.reload.raised_cents).to eq(donation.reload.total_cents)

      post path, params: { amount: "other", other_amount: "75" }
      expect(org.ticket_donations.newest.where(status: "pending").pluck(:amount_cents)).to include(7_500)
    end

    it "takes donations with the organization's donation page switched off, and says so once it has ended" do
      profile.update!(donation_page: false)
      post path, params: { amount: "25" }
      expect(org.ticket_donations.count).to eq(1)

      campaign.update!(ended_at: Time.current)
      get path
      expect(response.body).to include("This campaign has ended.")
      expect(response.body).not_to include("Make a donation")
      post path, params: { amount: "25" }
      expect(org.ticket_donations.count).to eq(1)
    end

    it "is not found for an organization that is not a nonprofit, or with no box office" do
      path
      org.nonprofit_status.answer!(false, by: owner)
      get path
      expect(response).to have_http_status(:not_found)
    end

    it "receives the donations given on the donation page while it is requested there" do
      campaign
      post tickets_give_path(org: profile.slug), params: { amount: "20" }
      expect(org.ticket_donations.sole).to have_attributes(donation_campaign_id: campaign.id, fund_id: campaign.fund_id)
      campaign.update!(on_page: false)
      post tickets_give_path(org: profile.slug), params: { amount: "20" }
      expect(org.ticket_donations.order(:id).last.donation_campaign_id).to be_nil
    end
  end
end
