# frozen_string_literal: true

require "rails_helper"

# A run's Money (the courses refresh, Tim 2026-12-21): what came in, who is
# paid, and paying it. Only "Paying it" differs by plan. On the Producer plan
# the organization chooses how instructors are paid: it pays them itself, or
# CocoScout pays them for $5.00 per person paid per month.
RSpec.describe "A run's Money", type: :request do
  let(:password) { "Password123!" }
  let(:owner) { create(:user, password: password) }
  let!(:org) { create(:organization, name: "Stars & Garters", owner: owner) }
  let!(:owner_role) { create(:organization_role, :manager, user: owner, organization: org) }
  let!(:production) { create(:production, organization: org, production_type: "course", name: "Card Magic") }
  let!(:run) { create(:course_offering, production: production, price_cents: 4500) }
  let(:dan) { create(:person, name: "Dan Example", email: "dan@example.com") }

  before do
    9.times { create(:course_registration, course_offering: run, amount_cents: 4500, status: "confirmed") }
    run.course_offering_instructors.create!(person: dan, payout_type: "percentage", payout_percentage: 50)
    allow(Stripe::Transfer).to receive(:create) { |args| double(id: "tr_#{args[:destination]}") }
    allow(Stripe).to receive(:api_key).and_return("sk_test_x")
    post handle_signin_path, params: { email_address: owner.email_address, password: password }
  end

  def make_payable(record)
    record.update!(stripe_account_id: "acct_#{record.class.name.downcase}_#{record.id}", payouts_enabled: true)
    record
  end

  def doc = Nokogiri::HTML(response.body)
  def row(key) = doc.at_css("[data-paid-row='#{key}']").text.squish
  def paying = doc.at_css("[data-money-paying]").text.squish

  it "is one section of the run's page, with what came in, who is paid, and no link into the Money section" do
    get manage_course_money_path(run)

    expect(response).to have_http_status(:ok)
    expect(doc.at_css("[data-run-sections] [aria-current=page]").text.squish).to eq("Money")
    expect(doc.at_css("[data-money-in]").text.squish).to include("9 students paid", "$405.00", "This run keeps", "Every payment")
    expect(row(dan.id)).to include("Dan Example", "50% of what this run takes in, after fees", "$202.50")
    expect(response.body).not_to include("Financials", "feature_paywall")
    expect(doc.at_css("[data-run-money]").text).not_to include("Stripe")
  end

  describe "on the Producer plan, paying instructors itself (how every organization starts)" do
    it "sends everything the run keeps to the organization's bank account, and has the instructor marked as paid" do
      make_payable(org)
      get manage_course_money_path(run)
      expect(row(dan.id)).to include("You pay them", "$202.50")
      expect(row("organization")).to include("Stars & Garters", "Ready to pay", "$405.00")
      expect(paying).to include("Stars & Garters pays its instructors itself", "Pay Stars & Garters now")
      expect(response.body).not_to include("$5.00 for paying")

      post manage_course_money_pay_path(run)
      expect(flash[:notice]).to eq("Paid 1 person to their bank.")
      batch = PayoutBatch.last
      expect(batch.items.map { |item| [ item.payee, item.amount_cents, item.status ] }).to eq([ [ org, 40_500, "paid" ] ])
      expect(CourseInstructorPayFee.count).to eq(0)
      payout = run.reload.course_offering_payout
      expect(payout).not_to be_paid

      line = payout.line_items.sole
      post manage_course_money_mark_paid_path(run, line), params: { method: "check", notes: "No. 1042" }
      expect(flash[:notice]).to eq("Dan Example is marked as paid.")
      expect(line.reload).to have_attributes(paid?: true, payment_method: "check")
      expect(payout.reload).to be_paid

      get manage_course_money_path(run)
      expect(paying).to include("Everyone is paid.")
    end

    it "says the organization has no bank account as a state of its row, with the way to add one" do
      get manage_course_money_path(run)
      expect(row("organization")).to include("Needs a bank account")
      expect(paying).to include("Stars & Garters has no bank account on CocoScout yet", "Add your bank account")
      expect(response.body).not_to include("Pay Stars & Garters now")
    end
  end

  describe "on the Producer plan, with CocoScout paying the instructors" do
    before do
      patch manage_course_settings_instructor_pay_path, params: { course_instructor_pay: "cocoscout" }
      expect(flash[:notice]).to eq("CocoScout pays your instructors, for $5.00 per person paid per month.")
      make_payable(org)
      make_payable(dan)
    end

    it "pays the instructor and the organization together, and takes $5.00 from the organization's share, once per month" do
      get manage_course_money_path(run)
      expect(row(dan.id)).to include("Ready to pay", "$202.50")
      expect(row("organization")).to include("After $5.00 for paying Dan Example", "$197.50")
      expect(paying).to include("$5.00 per person paid per month", "$5.00 for paying Dan Example this month comes out of Stars & Garters' share", "Pay everyone now")

      post manage_course_money_pay_path(run)
      expect(flash[:notice]).to eq("Paid 2 people to their bank.")
      expect(PayoutBatch.last.items.map { |item| [ item.payee, item.amount_cents, item.status ] }).to contain_exactly([ dan, 20_250, "paid" ], [ org, 19_750, "paid" ])

      fee = CourseInstructorPayFee.sole
      expect(fee).to have_attributes(organization: org, person: dan, amount_cents: 500, course_offering_payout: run.reload.course_offering_payout)
      expect(OrgCashEntry.find_by(source: fee)).to have_attributes(entry_type: "instructor_pay_fee", amount_cents: -500)
      expect(CocoScoutLedgerEntry.find_by(source: fee, entry_type: "instructor_pay_fee").amount_cents).to eq(500)
      expect(run.reload.course_offering_payout).to be_paid

      # A second course the same month: Dan Example is paid again, and nothing more is taken.
      second = create(:course_offering, production: production, price_cents: 4500)
      4.times { create(:course_registration, course_offering: second, amount_cents: 4500, status: "confirmed") }
      second.course_offering_instructors.create!(person: dan, payout_type: "flat", payout_cents: 5_000)
      get manage_course_money_path(second)
      expect(row("organization")).to include("What the run keeps after everyone else", "$130.00")
      expect(response.body).not_to include("$5.00 for paying Dan Example this month")
      post manage_course_money_pay_path(second)
      expect(CourseInstructorPayFee.count).to eq(1)

      # The next month it is taken again.
      travel_to 1.month.from_now.beginning_of_month + 2.days do
        third = create(:course_offering, production: production, price_cents: 4500)
        create(:course_registration, course_offering: third, amount_cents: 4500, status: "confirmed")
        third.course_offering_instructors.create!(person: dan, payout_type: "flat", payout_cents: 1_000)
        expect(CoursePayoutSettlement.new(CourseRunMoney.new(third).payout).fee_cents).to eq(500)
      end
    end

    it "stops, and says why, when the organization's share is less than the $5.00" do
      run.course_offering_instructors.first.update!(payout_type: "percentage", payout_percentage: 99.5)
      post manage_course_money_pay_path(run)
      expect(flash[:alert]).to eq("Stars & Garters keeps $2.02 from this run, which is less than the $5.00 for paying Dan Example. Pay Dan Example yourself, or wait until the run has taken in more.")
      expect(PayoutBatch.count).to eq(0)
      expect(CourseInstructorPayFee.count).to eq(0)
    end

    it "takes nothing when the owner is the only one paid" do
      run.course_offering_instructors.destroy_all
      get manage_course_money_path(run)
      expect(row("organization")).to include("$405.00")
      post manage_course_money_pay_path(run)
      expect(CourseInstructorPayFee.count).to eq(0)
      expect(PayoutBatch.last.items.sole).to have_attributes(payee: org, amount_cents: 40_500)
    end
  end

  describe "on Pro" do
    before { org.update!(comped_indefinitely: true) }

    it "has no choice to make: the instructor joins the payout run, and the organization's share stays in its balance" do
      make_payable(dan)
      get manage_course_money_path(run)
      expect(row("organization")).to include("Stays in your CocoScout balance", "$202.50")
      expect(paying).to include("Add to the payout run")
      expect(response.body).not_to include("$5.00", "pays its instructors itself")

      post manage_course_money_pay_path(run)
      expect(flash[:alert]).to eq("Pay this run from your payout run, in Money.")
      post manage_course_money_add_to_run_path(run)
      expect(flash[:notice]).to eq("Added 1 person to the payout run.")
      expect(PayoutBatch.last.items.sole).to have_attributes(payee: dan, amount_cents: 20_250)
      expect(CourseInstructorPayFee.count).to eq(0)

      get manage_course_settings_section_path(section: "payments")
      expect(response.body).not_to include("Paying your instructors")
      patch manage_course_settings_instructor_pay_path, params: { course_instructor_pay: "cocoscout" }
      expect(flash[:alert]).to eq("On Pro, instructors are paid from your payout run.")
    end
  end

  it "changes what one instructor is paid for this run alone, from their row's menu" do
    CourseInstructors.set!(production, [ { person_id: dan.id, payout_type: "percentage", payout_percentage: 50 } ])
    get manage_course_money_path(run)
    expect(response.body).to include("Change what they&#39;re paid for this run", "What they&#39;re paid for this run")

    post manage_course_money_change_pay_path(run, dan.id), params: { payout_type: "flat", payout_value: "150" }
    expect(flash[:notice]).to eq("Dan Example is paid $150.00 for this run.")
    expect(run.reload).to be_own_instructors
    expect(run.course_offering_payout.reload.line_items.sole.amount_cents).to eq(15_000)
    # The course still pays what it paid.
    expect(CourseInstructors.of(production).sole).to have_attributes(payout_type: "percentage")

    get manage_course_money_path(run)
    expect(row(dan.id)).to include("$150.00 for this run · this run only", "$150.00")

    post manage_course_money_change_pay_path(run, dan.id), params: { payout_type: "none" }
    expect(flash[:notice]).to eq("Dan Example is paid nothing.")
    expect(run.course_offering_payout.reload.line_items).to be_empty
    get manage_course_money_path(run)
    expect(row(dan.id)).to include("No payout")
    expect(row("organization")).to include("$405.00")
  end

  it "shows the Producer choice in Courses settings, and lists every run with its money on the course's page" do
    get manage_course_settings_section_path(section: "payments")
    card = doc.at_css("[data-settings-card='course-instructor-pay']")
    expect(card.text.squish).to include("Paying your instructors", "You pay them yourself", "CocoScout pays them", "$5.00 per person paid per month",
                                        "An instructor paid for two courses in one month is $5.00 once.", "Sending Stars & Garters its own part never costs anything.")
    expect(card.at_css("input[value=self]")["checked"]).to be_present

    get manage_course_money_path(run)
    get manage_course_setup_path(production)
    table = doc.at_css("[data-settings-card='course-every-run']")
    expect(table.text.squish).to include("Every run", "Kept after fees", "$405.00", "Paid to others", "$202.50", "Stars & Garters keeps")
  end
end
