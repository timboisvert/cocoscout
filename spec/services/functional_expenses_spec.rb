# frozen_string_literal: true

require "rails_helper"

# A nonprofit's statement of functional expenses (1.6): the spending in
# Books by what it was for, with a shared cost split by a share set once.
RSpec.describe FunctionalExpenses do
  let(:owner) { create(:user) }
  let(:org) { create(:organization, :pro, owner: owner, books_categories_set_up_at: Time.current) }
  let(:year) { Date.current.beginning_of_year..Date.current.end_of_year }

  def spend!(dollars, category)
    org.money_records.create!(kind: "out", on: Date.current, amount_cents: dollars * 100, category_key: category, via: "bank", recorded_by: owner)
  end

  def account(key) = ChartOfAccounts.account(org, key)

  before { org.nonprofit_status.answer!(true, by: owner, details: { kind: "c3" }) }

  it "gives each category its usual function until the organization sets its own" do
    expect(described_class.split_for(account(:performer_pay))).to eq(program: 100, management: 0, fundraising: 0)
    expect(described_class.split_for(account(:professional_services))).to eq(program: 0, management: 100, fundraising: 0)
    expect(described_class.split_for(account(:fundraising_costs))).to eq(program: 0, management: 0, fundraising: 100)
  end

  it "splits a shared cost by its shares, and the parts always add up" do
    spend!(1_000, "venue")
    spend!(333, "marketing")
    spend!(500, "professional")
    described_class.set!(account(:venue), program: "80", management: "15", fundraising: "5")
    described_class.set!(account(:marketing), program: 33, management: 33, fundraising: 34)

    statement = described_class.new(org, year)
    rent = statement.rows.find { |row| row.account.key == "venue" }
    expect(rent).to have_attributes(cents: 100_000, program_cents: 80_000, management_cents: 15_000, fundraising_cents: 5_000)
    statement.rows.each { |row| expect(row.program_cents + row.management_cents + row.fundraising_cents).to eq(row.cents) }
    expect(statement.total_cents).to eq(183_300)
    expect(statement.total(:program) + statement.total(:management) + statement.total(:fundraising)).to eq(183_300)
    expect(statement.share(:program)).to eq(50)
    expect(statement.shared.map(&:key)).to contain_exactly("venue", "marketing")
    expect(described_class.split_words(account(:venue))).to eq("80% · 15% · 5%")
  end

  it "refuses shares that don't add up to 100" do
    expect { described_class.set!(account(:venue), program: 80, management: 15, fundraising: 10) }.to raise_error(described_class::Error, /add up to 105%/)
    expect { described_class.set!(account(:venue), program: "lots", management: 0, fundraising: 0) }.to raise_error(described_class::Error)
    expect(account(:venue).program_percent).to be_nil
  end

  describe "on the Statements page", type: :request do
    let(:password) { "Password123!" }
    let(:owner) { create(:user, password: password) }

    def sign_in
      create(:organization_role, :manager, user: owner, organization: org)
      post handle_signin_path, params: { email_address: owner.email_address, password: password }
      get manage_path
    end

    it "is a nonprofit's fourth statement, with its numbers, a PDF, and a CSV" do
      spend!(1_000, "venue")
      sign_in
      get manage_money_statements_path(kind: "functional")
      page = Nokogiri::HTML(response.body)
      expect(page.at_css("[data-functional-expenses]").text).to include("Statement of functional expenses", "Program", "Management and general", "Fundraising", "$1,000.00", "Share of all spending")
      expect(page.at_css("[data-functional-source]").text).to include("Every spending category has a usual function.")

      patch manage_money_statement_functions_path, params: { functions: { account(:venue).id => { program: "70", management: "20", fundraising: "10" } } }
      expect(flash[:notice]).to include("Saved")
      get manage_money_statements_path(kind: "functional")
      expect(Nokogiri::HTML(response.body).at_css("[data-functional-shared]").text).to include("70% · 20% · 10%")
      expect(response.body).to include("$700.00", "$200.00", "$100.00")

      patch manage_money_statement_functions_path, params: { functions: { account(:venue).id => { program: "70", management: "20", fundraising: "20" } } }
      expect(flash[:alert]).to include("add up to 100%")

      get manage_money_statements_path(kind: "functional", format: :csv)
      expect(response.body).to include("Statement of functional expenses", "Program", "700.00")
      get manage_money_statements_path(kind: "functional", format: :pdf)
      expect(response.media_type).to eq("application/pdf")
    end

    it "is not offered to an organization that is not a nonprofit" do
      org.nonprofit_status.answer!(false, by: owner)
      sign_in
      get manage_money_statements_path(kind: "functional")
      expect(response.body).not_to include("Functional expenses", "data-functional-expenses")
    end
  end
end
