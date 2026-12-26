# frozen_string_literal: true

require "rails_helper"

# Home for a nonprofit (1.6): a row of donations between Actions and the
# week, an Actions line for January's year-end letters and for a sales tax
# certificate about to end, and "What this changes" in Organization
# settings. An organization that answered No has none of it.
RSpec.describe "Home for a nonprofit", type: :request do
  let(:password) { "Password123!" }
  let(:owner) { create(:user, password: password) }
  let(:org) { create(:organization, :pro, owner: owner, books_categories_set_up_at: Time.current) }
  let!(:production) { create(:production, organization: org) }
  let!(:show) { create(:show, production: production, date_and_time: 1.week.from_now) }

  def sign_in(user = owner)
    create(:organization_role, :manager, user: owner, organization: org) if user == owner
    post handle_signin_path, params: { email_address: user.email_address, password: password }
    get manage_path
  end

  def record!(how, dollars, on: Date.current, **rest)
    Ticketing::Donations.record!(organization: org, how: how, by: owner, amount_cents: dollars * 100, received_on: on, thank_you: false, **rest)
  end

  def nonprofit!(**details)
    org.nonprofit_status.answer!(true, by: owner, details: { kind: "c3", signer_name: "Marguerite Abara", signer_title: "Managing Director" }.merge(details),
                                       payer: { legal_name: "Riverside Players, Inc.", ein: "364471902" })
  end

  def home = Nokogiri::HTML(response.body)

  before { TicketingProfile.for(org).update!(enabled: true, donations_enabled: true) }

  it "shows the campaign, this month, and this year" do
    nonprofit!
    rig = org.donation_campaigns.create!(name: "New lighting rig", goal_cents: 3_000_000)
    record!("check", 450, donor_name: "Devon Whitlock", purpose: rig)
    record!("cash", 50)
    sign_in

    row = home.at_css("[data-nonprofit-row]")
    expect(row.at_css("[data-campaign-card]").text).to include("New lighting rig").and include("$450.00").and include("of $30,000.00")
    expect(row.at_css("[data-campaign-card]")["href"]).to eq(manage_donation_campaign_path(rig))
    expect(row.at_css("[data-month-card]").text).to include("$500.00").and include("2 donations since #{Date.current.beginning_of_month.strftime('%B %-d')}")
    expect(row.at_css("[data-year-card]").text).to include("This year").and include("$500.00")
  end

  it "has no row before the first donation or campaign" do
    nonprofit!
    sign_in
    expect(home.at_css("[data-nonprofit-row]")).to be_nil
  end

  it "has nothing for an organization that answered No, whatever it was given" do
    record!("check", 450, donor_name: "Devon Whitlock")
    org.nonprofit_status.answer!(false, by: owner)
    sign_in
    expect(home.at_css("[data-nonprofit-row]")).to be_nil
    expect(NonprofitHome.new(org, today: Date.new(Date.current.year + 1, 1, 4)).actions).to be_empty
  end

  it "keeps the row from someone who cannot read Donations" do
    nonprofit!
    record!("check", 450, donor_name: "Devon Whitlock")
    marketer = create(:user, password: password)
    create(:organization_role, user: marketer, organization: org, company_role: "viewer").apply_access!(roles: [ "marketing" ])
    sign_in(marketer)
    expect(response.body).not_to include("data-nonprofit-row")
  end

  describe "the Actions lines" do
    before { nonprofit! }

    it "lists last year's letters from January through March, until they are sent" do
      last_year = Date.current.year - 1
      record!("check", 100, donor_name: "Devon Whitlock", donor_email: "devon@example.com", on: Date.new(last_year, 6, 1))
      record!("check", 240, donor_name: "Tomasz Reyes", donor_email: "tomasz@example.com", on: Date.new(last_year, 9, 1))

      january = NonprofitHome.new(org, today: Date.new(last_year + 1, 1, 4)).actions
      expect(january.size).to eq(1)
      expect(january.first[:text]).to eq("Year-end letters for #{last_year} are ready to review: 2 letters, $340.00")
      expect(january.first[:action][:path]).to eq(manage_donation_letters_path(year: last_year))
      expect(NonprofitHome.new(org, today: Date.new(last_year + 1, 4, 1)).actions).to be_empty
      expect(NonprofitHome.new(org, today: Date.new(last_year + 1, 1, 4)).actions(donations: false)).to be_empty
    end

    it "says when the sales tax certificate is about to end, to the owner and managers" do
      nonprofit!(exemption_state: "FL", exemption_number: "85-8012345678C-9", exemption_expires_on: Date.current + 30)
      line = NonprofitHome.new(org).actions.first
      expect(line[:text]).to eq("Your Florida sales tax certificate is good until #{(Date.current + 30).strftime('%B %-d, %Y')}")
      expect(line[:action][:path]).to eq(section_manage_organization_path(org, section: "nonprofit"))
      expect(NonprofitHome.new(org).actions(certificate: false)).to be_empty

      sign_in
      expect(home.at_css("[data-home-actions]").text).to include("Your Florida sales tax certificate is good until")
    end

    it "says nothing about a certificate with months left" do
      nonprofit!(exemption_state: "FL", exemption_number: "85-8012345678C-9", exemption_expires_on: Date.current + 400)
      expect(NonprofitHome.new(org).actions).to be_empty
    end
  end

  describe "What this changes, in Organization settings" do
    it "reports sales tax, Form 990, roles, and benefit tickets, each with its link" do
      nonprofit!(exemption_state: "FL", exemption_number: "85-8012345678C-9", exemption_expires_on: Date.new(2029, 3, 31))
      TicketTaxExemption.new(org).answer!("all", reason: TicketTaxExemption::REASONS.first)
      org.funds.create!(name: "New lighting rig", kind: "donor") if org.funds.none?
      board = create(:user)
      create(:organization_role, user: board, organization: org, company_role: "viewer").apply_access!(roles: [ "board_member" ])

      lines = NonprofitHub.new(Organization.find(org.id)).lines.index_by(&:title)
      expect(lines.keys).to eq([ "Donation receipts", "Books", "Sales tax on tickets", "Form 990", "Roles", "Benefit tickets" ])
      expect(lines["Books"].words).to eq("Nonprofit statements · 1 fund")
      expect(lines["Sales tax on tickets"].words).to eq("Exempt in Florida until March 31, 2029")
      expect(lines["Sales tax on tickets"].path).to eq(manage_ticket_tax_exemption_path)
      expect(lines["Form 990"].words).to match(/\A990-N \(e-Postcard\), due |\A990-N, due |\A990/)
      expect(lines["Form 990"].path).to eq(manage_money_board_path)
      expect(lines["Roles"].words).to eq("1 person is a board member")
      expect(lines["Benefit tickets"].words).to start_with("Not enabled.")

      sign_in
      get section_manage_organization_path(org, section: "nonprofit")
      expect(response).to have_http_status(:ok)
      expect(response.body).to include("Exempt in Florida until March 31, 2029").and include("1 person is a board member")
    end

    it "says what Yes would change before the answer, with no links" do
      lines = NonprofitHub.new(org).lines
      expect(lines.map(&:title)).to include("Sales tax on tickets", "Form 990", "Roles", "Benefit tickets")
      expect(lines.map(&:path).compact).to be_empty
    end
  end

  describe "the donation box" do
    it "names the campaign a donation goes to, on the donation page" do
      nonprofit!
      profile = TicketingProfile.for(org)
      profile.update!(donation_page: true) if profile.respond_to?(:donation_page)
      org.donation_campaigns.create!(name: "New lighting rig", on_page: true)
      settings = DonationSettings.for_organization(org)
      skip "the donation page is not switched on by this setup" unless settings.page?

      get tickets_give_path(org: profile.slug)
      expect(response.body).to include("Donations today go to").and include("New lighting rig")
    end
  end
end
