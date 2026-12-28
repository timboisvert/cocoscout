# frozen_string_literal: true

require "rails_helper"

# Money → Books → For your board and your tax return (1.6, Nonprofits): the
# board packet and the Form 990 summary.
RSpec.describe "The board packet and the Form 990 summary", type: :request do
  include ActiveJob::TestHelper

  let(:password) { "Password123!" }
  let(:owner) { create(:user, password: password) }
  let(:org) { create(:organization, :pro, owner: owner, books_categories_set_up_at: Time.current, created_at: 2.years.ago) }

  def sign_in(user = owner)
    create(:organization_role, :manager, user: owner, organization: org) if user == owner
    post handle_signin_path, params: { email_address: user.email_address, password: password }
    get manage_path
  end

  def record!(kind, dollars, category:, on: Date.current)
    org.money_records.create!(kind: kind, on: on, amount_cents: dollars * 100, category_key: category, via: "bank", recorded_by: owner)
  end

  def board_member!
    user = create(:user, password: password)
    create(:organization_role, user: user, organization: org, company_role: "viewer").apply_access!(roles: [ "board_member" ])
    user
  end

  before { org.nonprofit_status.answer!(true, by: owner, details: { kind: "c3" }) }

  it "is a nonprofit's page only" do
    org.nonprofit_status.answer!(false, by: owner)
    sign_in
    get manage_money_board_path
    expect(response).to redirect_to(manage_money_books_path)
    get manage_money_books_path
    expect(response.body).not_to include(manage_money_board_path)
  end

  it "ticks every page until the organization chooses, and keeps the choice" do
    sign_in
    get manage_money_books_path
    expect(response.body).to include(manage_money_board_path)
    get manage_money_board_path
    page = Nokogiri::HTML(response.body)
    expect(page.css("[data-board-packet] input[type=checkbox][checked]").size).to eq(6)
    expect(page.at_css("[data-board-count]").text).to include("Nobody has the Board member role yet.")

    patch manage_money_board_path, params: { pages: [ "", "activities", "cash", "made_up" ] }
    expect(BoardPacket.chosen(org.reload)).to eq(%w[activities cash])
    get manage_money_board_path
    expect(Nokogiri::HTML(response.body).css("[data-board-packet] input[type=checkbox][checked]").map { |box| box["value"] }).to eq(%w[activities cash])
  end

  it "makes one PDF from the books and the box office" do
    record!("in", 1_200, category: "donation", on: Date.current.prev_month)
    record!("out", 300, category: "venue", on: Date.current.prev_month)
    sign_in
    get manage_money_board_packet_path
    expect(response.media_type).to eq("application/pdf")
    expect(response.body).to start_with("%PDF")

    packet = BoardPacket.new(org)
    expect(packet.month).to eq(Date.current.prev_month.beginning_of_month)
    expect(packet.pages.map(&:key)).to eq(BoardPacket::KEYS)
    activities = packet.activities
    expect(activities[:bottom].month_cents).to eq(90_000)
    expect(activities[:sections].first.last.last).to have_attributes(month_cents: 120_000, total: true)
    expect(packet.cash_total_cents).to eq(90_000)
  end

  it "emails it to the people with the Board member role" do
    lucille = board_member!
    sign_in
    get manage_money_board_path
    expect(Nokogiri::HTML(response.body).at_css("[data-board-count]").text).to include("Goes to the 1 person with the Board member role.")

    perform_enqueued_jobs { post manage_money_board_email_path }
    expect(flash[:notice]).to include("on its way to 1 person")
    mail = ActionMailer::Base.deliveries.last
    expect(mail.to).to eq([ lucille.email_address ])
    expect(mail.subject).to include(org.name, "board packet")
    expect(mail.attachments.map(&:filename)).to include(a_string_ending_with(".pdf"))
  end

  it "lets a board member read it and change nothing" do
    lucille = board_member!
    sign_in(lucille)
    get manage_money_board_path
    expect(response).to have_http_status(:ok)
    expect(response.body).not_to include("Email it to the board")
    patch manage_money_board_path, params: { pages: [ "cash" ] }
    expect(BoardPacket.chosen(org.reload)).to eq(BoardPacket::KEYS)
    post manage_money_board_email_path
    expect(ActionMailer::Base.deliveries).to be_empty
    get manage_money_statements_path
    expect(response).to have_http_status(:ok)
  end

  describe "the Form 990 summary" do
    it "chooses the return from the year's receipts and total assets" do
      record!("in", 40_000, category: "donation")
      expect(Form990Summary.new(org).form).to eq(:n)
      record!("in", 60_000, category: "tickets")
      summary = Form990Summary.new(org)
      expect(summary.gross_receipts_cents).to eq(100_000_00)
      expect(summary.form).to eq(:ez)
      record!("in", 100_000, category: "tickets")
      expect(Form990Summary.new(org).form).to eq(:full)
    end

    it "lays the year out in the form's order, and the parts agree" do
      record!("in", 40_000, category: "donation")
      record!("in", 60_000, category: "tickets")
      record!("in", 5_000, category: "bar")
      record!("out", 2_000, category: "bar_purchases")
      record!("out", 30_000, category: "performer_pay")
      record!("out", 12_000, category: "venue")
      record!("out", 3_000, category: "professional")
      summary = Form990Summary.new(org)
      one = summary.part_one.index_by(&:number)
      expect(one["1"].cents).to eq(40_000_00)
      expect(one["2"].cents).to eq(60_000_00)
      expect(one["7c"].cents).to eq(3_000_00)
      expect(one["9"].cents).to eq(103_000_00)
      expect(one["13"].cents).to eq(33_000_00)
      expect(one["14"].cents).to eq(12_000_00)
      expect(one["17"].cents).to eq(45_000_00)
      expect(one["18"].cents).to eq(58_000_00)
      expect(one["21"].cents - one["19"].cents - one["20"].cents).to eq(one["18"].cents)

      two = summary.part_two.index_by(&:number)
      expect(two["25"].cents - two["26"].cents).to eq(two["27"].cents)
      expect(two["27"].cents).to eq(one["21"].cents)
      expect(two["22"].cents).to eq(58_000_00)

      three = summary.part_three
      expect(three.last).to have_attributes(number: "32", cents: 44_000_00)
    end

    it "shows on the page, and each part opens" do
      record!("in", 60_000, category: "tickets")
      sign_in
      get manage_money_board_path
      page = Nokogiri::HTML(response.body)
      expect(page.at_css("[data-gross-receipts]").text).to eq("$60,000.00")
      expect(page.at_css("[data-form-chosen]").text).to include("Form 990-EZ")
      expect(page.at_css("[data-form-990]").text).to include("you are on track for Form 990-EZ", "Balance sheets (Part II)")

      %w[one two three].each do |part|
        get manage_money_form990_part_path(part: part)
        expect(response).to have_http_status(:ok)
        expect(response.body).to include("Your accountant files the return.")
      end
      get manage_money_form990_part_path(part: "one", format: :csv)
      expect(response.body).to include("Program service revenue", "60000.00")
    end
  end
end
