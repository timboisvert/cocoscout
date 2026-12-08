# frozen_string_literal: true

require "rails_helper"

# Money → Taxes (Tim, 2026-11-28): the one place for every tax. The hub
# gathers what the pages under it know (who needs a 1099, whose W-9 is
# missing, which sales tax returns are due, the year for the return) and
# leads into each.
RSpec.describe "Manage::Taxes", type: :request do
  let(:password) { "Password123!" }
  let(:owner) { create(:user, password: password) }
  let!(:org) { create(:organization, :pro, name: "Stars & Garters", owner: owner) }
  let!(:owner_role) { create(:organization_role, :manager, user: owner, organization: org) }
  let(:december) { Time.zone.local(2026, 12, 5, 12) }

  let(:sam) { create(:person, name: "Sam Staffer", email: "sam@example.com", user: create(:user)) }
  let!(:member) { create(:organization_staff_member, organization: org, person: sam, acknowledged_at: 1.year.ago) }
  let(:thea) { create(:person, name: "Thea Fox", email: "thea@example.com", user: create(:user)) }
  let(:noor) { create(:person, name: "Noor Near", email: "noor@example.com", user: create(:user)) }

  def sign_in(user)
    post handle_signin_path, params: { email_address: user.email_address, password: password }
  end

  def pay!(person, cents, category: "performer", at: Time.zone.local(2026, 6, 1), label: "Show pay")
    batch = create(:payout_batch, organization: org, kind: "staff_pay", status: "completed", payday: at.to_date)
    item = PayoutBatchItem.create!(payout_batch: batch, payee: person, amount_cents: cents, status: "pending")
    PayoutContribution.create!(payout_batch: batch, payout_batch_item: item, payee: person, category: category, amount_cents: cents, label: label)
    item.update!(status: "paid", paid_at: at)
    PayoutLedgerEntry.post!(organization: org, payee: person, entry_type: "payout", amount_cents: -cents, source: item, occurred_at: at, category: category)
  end

  around { |example| travel_to(december) { example.run } }

  it "gathers the people who need a 1099, class by class, with the way into each page" do
    pay!(sam, 1_400_00, category: "staffing", label: "Worked hours (56h)", at: Time.zone.local(2026, 5, 1))
    pay!(sam, 1_200_00, at: Time.zone.local(2026, 9, 1))
    pay!(thea, 7_200_00)
    pay!(noor, 1_200_00)
    sign_in(owner)

    get manage_money_taxes_path
    expect(response).to have_http_status(:ok)
    body = response.body
    expect(body).to include("data-tax-hub", "To do", "The people you paid in 2026", "Needs a 2026 1099")
    # The cards lead into each page.
    expect(body).to include(manage_money_tax_1099s_path(tax_year: 2026), manage_staffing_taxes_path)
    # Sam is over the line only with staff pay and show pay together; Thea on show pay alone.
    expect(body).to include("Sam Staffer", "Thea Fox", manage_money_tax_1099s_person_path(thea, tax_year: 2026))
    needs = body[/data-tax-needs.*?<\/div>\s*<\/div>/m].to_s
    expect(needs).to include("Staff pay $1,400", "Show pay $1,200", "$7,200")
    expect(needs).not_to include("Noor Near")
    # Class by class, and each person once in the total.
    classes = body[/data-tax-classes.*?<\/table>/m].to_s
    expect(classes).to include("Staff", "Performers", "Everyone", ERB::Util.html_escape(manage_money_tax_1099s_path(tax_year: 2026, paid_as: "staff")))
    # 1099s wait for the year to end.
    expect(body).to include("Create and review them from January 1", "due February 1, 2027")
    # No sales tax collected: the hub doesn't mention it.
    expect(body).not_to include("data-tax-sales", "data-todo-sales-tax")
  end

  it "says so when nobody needs a 1099 yet" do
    pay!(noor, 300_00)
    sign_in(owner)

    get manage_money_taxes_path
    expect(response.body).to include("nobody needs a 1099 yet")
    expect(response.body).not_to include("data-tax-needs")
  end

  it "keeps people's pay and tax forms from someone who isn't a manager" do
    pay!(thea, 7_200_00)
    viewer = create(:user, password: password)
    create(:organization_role, user: viewer, organization: org, company_role: "viewer")
    sign_in(viewer)

    get manage_money_taxes_path
    expect(response.body).not_to include("Thea Fox")
    expect(response.body).not_to include(manage_money_tax_1099s_path)
  end

  describe "an organization that collects sales tax" do
    let(:listing) do
      create(:ticket_listing, organization: org,
                              show: create(:show, production: create(:production, organization: org), date_and_time: Time.zone.local(2026, 12, 12, 19, 30)))
    end
    let!(:general) { listing.ticket_tiers.create!(name: "General", price_cents: 2_000) }

    # Two tickets at $20.00 with 10.25% on top: $4.10 of tax.
    # (The whole example already runs in December; a block inside a block
    # isn't allowed, so the clock is moved and put back.)
    def sell(at)
      travel_to(at)
      order = TicketCheckout.start!(listing: listing, quantities: { general.id.to_s => "2" })
      order.update!(buyer_name: "Dana Scully", buyer_email: "dana@example.com")
      TicketOrderSettlement.settle!(order, payment_intent_id: "pi_#{at.to_i}")
    ensure
      travel_to(december)
    end

    before do
      org.update!(stripe_account_id: "acct_hub", payouts_enabled: true)
      TicketingProfile.for(org).update!(enabled: true)
      TicketTaxSetting.save!(org, name: "Sales tax", percent: "10.25", mode: "added")
      sell(Time.zone.local(2026, 10, 5, 12))
      sign_in(owner)
    end

    it "lists the return to file, and says to enter where the tax is paid while nothing is entered" do
      get manage_money_taxes_path
      todo = response.body[/data-todo-sales-tax.*?<\/li>/m].to_s
      expect(todo).to include("Sales tax: the October 2026 return, $4.10", "Enter where this tax is paid to see when each return is due.", manage_ticket_taxes_path)
      expect(response.body).to include("data-tax-sales", "Sales tax in 2026")
    end

    it "gives the return its due date once the schedule is entered, and says when it is late" do
      org.sales_tax_schedules.create!(tax_name: "Sales tax", agency_name: "State Department of Revenue", frequency: "monthly", due_day: 20)

      get manage_money_taxes_path
      expect(response.body[/data-todo-sales-tax.*?<\/li>/m].to_s).to include("Sales tax: the October 2026 return, $4.10", "It was due November 20.")

      travel_to(Time.zone.local(2026, 11, 12, 12))
      sign_in(owner)
      get manage_money_taxes_path
      expect(response.body[/data-todo-sales-tax.*?<\/li>/m].to_s).to include("It is due November 20.")
    end
  end

  it "is a card on Money, and the year summary's old address still answers" do
    sign_in(owner)

    get manage_money_index_path
    expect(response.body).to include(manage_money_taxes_path, "1099s, W-9s, sales tax, and the year for your return")

    get "/manage/money/books/taxes", params: { year: 2026 }
    expect(response).to redirect_to("/manage/money/taxes/year?year=2026")
    get "/manage/money/books/taxes.csv", params: { year: 2026 }
    expect(response).to redirect_to("/manage/money/taxes/year.csv?year=2026")
  end
end
