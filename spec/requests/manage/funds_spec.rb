# frozen_string_literal: true

require "rails_helper"

# Money → Books → Funds (1.6, Nonprofits): money given for a purpose, by
# name. Each fund's balance is counted from the books' own lines, General
# is everything else, and together they are the organization's net assets.
RSpec.describe "Funds", type: :request do
  let(:password) { "Password123!" }
  let(:owner) { create(:user, password: password) }
  let(:org) { create(:organization, :pro, owner: owner, books_categories_set_up_at: Time.current) }

  def sign_in
    create(:organization_role, :manager, user: owner, organization: org)
    post handle_signin_path, params: { email_address: owner.email_address, password: password }
    get manage_path
  end

  def record!(kind, dollars, category:, fund: nil, on: Date.current)
    org.money_records.create!(kind: kind, on: on, amount_cents: dollars * 100, category_key: category, via: "bank", fund: fund, recorded_by: owner)
  end

  before { org.nonprofit_status.answer!(true, by: owner, details: { kind: "c3" }) }

  it "is a nonprofit's page only" do
    org.nonprofit_status.answer!(false, by: owner)
    sign_in
    get manage_money_funds_path
    expect(response).to redirect_to(manage_money_books_path)
    get manage_money_books_path
    expect(response.body).not_to include(manage_money_funds_path)
  end

  it "is one of Books' cards for a nonprofit" do
    sign_in
    get manage_money_books_path
    expect(response.body).to include(manage_money_funds_path)
  end

  it "adds a fund, changes it, and removes one nothing names" do
    sign_in
    post manage_money_funds_path, params: { fund: { name: " Youth  scholarships ", description: "Class fees for students who request help", kind: "donor" } }
    fund = org.funds.sole
    expect(fund).to have_attributes(name: "Youth scholarships", kind: "donor")

    patch manage_money_fund_path(fund), params: { fund: { kind: "grant", spend_by: "2027-06-30" } }
    expect(fund.reload).to have_attributes(kind: "grant", spend_by: Date.new(2027, 6, 30))
    expect(fund.description_words).to eq("Class fees for students who request help; to be spent by June 30, 2027")

    post manage_money_funds_path, params: { fund: { name: "youth scholarships", kind: "donor" } }
    expect(org.funds.count).to eq(1)
    expect(flash[:alert]).to include("already a fund")
    post manage_money_funds_path, params: { fund: { name: "General", kind: "donor" } }
    expect(org.funds.count).to eq(1)

    delete manage_money_fund_path(fund)
    expect(org.funds.count).to eq(0)
  end

  it "counts each fund from the books, with General as everything else" do
    rig = org.funds.create!(name: "New lighting rig", kind: "donor")
    record!("in", 1_000, category: "donations")
    record!("in", 500, category: "donations", fund: rig)
    record!("out", 300, category: "supplies")
    record!("out", 200, category: "equipment", fund: rig)

    balances = FundBalances.new(org)
    general, restricted = balances.rows
    expect(general).to have_attributes(name: "General", in_cents: 100_000, out_cents: 30_000, balance_cents: 70_000)
    expect(restricted).to have_attributes(name: "New lighting rig", in_cents: 50_000, out_cents: 20_000, balance_cents: 30_000)
    expect(balances.net_assets_cents).to eq(100_000)
    expect(balances.without_restrictions_cents + balances.with_restrictions_cents).to eq(balances.net_assets_cents)

    sheet = BooksStatements.new(org).balance_sheet(Date.current)
    labels = sheet.sections.last.lines.to_h { |line| [ line.label, line.cents ] }
    expect(labels).to include("Without donor restrictions, from activities to date" => 70_000, "With donor restrictions" => 30_000)

    sign_in
    get manage_money_funds_path
    expect(response).to have_http_status(:ok)
    page = Nokogiri::HTML(response.body)
    expect(page.at_css("[data-fund-totals]").text.squish).to include("Without donor restrictions $700.00", "With donor restrictions $300.00", "$1,000.00")
    expect(page.at_css("[data-fund-row='#{rig.id}']").text.squish).to include("New lighting rig", "Restricted by donors", "$500.00", "$200.00", "$300.00")
  end

  it "never lets a fund be spent below $0.00, and puts away only an empty one" do
    rig = org.funds.create!(name: "New lighting rig", kind: "donor")
    record!("in", 500, category: "donations", fund: rig)
    over = org.money_records.new(kind: "out", on: Date.current, amount_cents: 60_000, category_key: "equipment", via: "bank", fund: rig)
    expect(over).not_to be_valid
    expect(over.errors.full_messages.to_sentence).to include("New lighting rig holds $500.00", "can't be spent below $0.00")

    sign_in
    delete manage_money_fund_path(rig)
    expect(rig.reload).not_to be_archived
    expect(flash[:alert]).to include("still holds money")

    spent = record!("out", 500, category: "equipment", fund: rig)
    expect(spent.update(amount_cents: 50_000, memo: "LED fixtures")).to be(true)
    delete manage_money_fund_path(rig)
    expect(rig.reload).to be_archived
  end

  it "offers the fund on Record money only to a nonprofit with funds" do
    sign_in
    get manage_new_money_record_path
    expect(response.body).not_to include("Which fund it is for")
    org.funds.create!(name: "New lighting rig", kind: "donor")
    get manage_new_money_record_path
    expect(response.body).to include("Which fund it is for", "Which fund it is spent from", "New lighting rig")
    post manage_money_records_path, params: { money_record: { kind: "in", on: Date.current, amount: "250", category_key: "grants", via: "bank", fund_id: org.funds.sole.id } }
    record = org.money_records.sole
    expect(record.fund.name).to eq("New lighting rig")
    expect(record.journal_entry.journal_lines.map(&:fund_id).compact).to eq([ record.fund_id ])
  end
end
