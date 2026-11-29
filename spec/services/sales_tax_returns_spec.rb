# frozen_string_literal: true

require "rails_helper"

# An organization's sales tax returns, worked out from what it entered
# about each tax and what was collected (Tim, 2026-11-28), and the notices
# about one coming due.
RSpec.describe SalesTaxReturns do
  let(:owner) { create(:user) }
  let!(:org) { create(:organization, :pro, name: "Little Theater", owner: owner, stripe_account_id: "acct_lt", payouts_enabled: true) }
  let(:listing) do
    create(:ticket_listing, organization: org,
                            show: create(:show, production: create(:production, organization: org), date_and_time: Time.zone.local(2026, 12, 12, 19, 30)))
  end
  let!(:general) { listing.ticket_tiers.create!(name: "General", price_cents: 2_000) }

  # Two tickets at $20.00 with 10.25% on top: $40.00 of sales, $4.10 of tax.
  def sell(at)
    travel_to(at) do
      order = TicketCheckout.start!(listing: listing, quantities: { general.id.to_s => "2" })
      order.update!(buyer_name: "Dana Scully", buyer_email: "dana@example.com")
      TicketOrderSettlement.settle!(order, payment_intent_id: "pi_#{at.to_i}")
    end
  end

  def schedule!(**attrs)
    org.sales_tax_schedules.create!({ tax_name: "Sales tax", agency_name: "State Department of Revenue", frequency: "monthly", due_day: 20 }.merge(attrs))
  end

  before do
    create(:organization_role, :manager, user: owner, organization: org)
    TicketingProfile.for(org).update!(enabled: true)
    TicketTaxSetting.save!(org, name: "Sales tax", percent: "10.25", mode: "added")
    sell(Time.zone.local(2026, 10, 5, 12))
    sell(Time.zone.local(2026, 11, 3, 12))
  end

  it "has nothing for an organization that collects no tax" do
    returns = described_class.new(create(:organization, :pro), today: Date.new(2026, 11, 12))
    expect(returns.any_tax?).to be(false)
    expect(returns.to_file).to be_empty
    expect(returns.upcoming).to be_empty
  end

  it "goes by the month, with no due date, until the organization enters where the tax is paid" do
    returns = described_class.new(org, today: Date.new(2026, 11, 12))
    expect(returns.any_tax?).to be(true)
    expect(returns.taxes.map { |tax| [ tax.name, tax.scheduled?, tax.rate_labels, tax.collected_on ] }).to eq([ [ "Sales tax", false, [ "10.25%" ], [ "tickets" ] ] ])

    october = returns.to_file.sole
    expect(october).to have_attributes(tax_name: "Sales tax", period_label: "October 2026", period_key: "2026-10", due_on: nil, state: :open, late?: false,
                                       agency_name: nil, sales_cents: 4_000, collected_cents: 410, to_pay_cents: 410)
    expect(returns.upcoming.sole).to have_attributes(period_label: "November 2026", state: :upcoming, to_pay_cents: 410)
  end

  it "gives each return its due date from the schedule, and says when it is late" do
    schedule!
    october = described_class.new(org, today: Date.new(2026, 11, 12)).to_file.sole
    expect(october).to have_attributes(due_on: Date.new(2026, 11, 20), state: :open, days_until_due: 8, agency_name: "State Department of Revenue")

    late = described_class.new(org, today: Date.new(2026, 12, 2))
    expect(late.to_file.map { |r| [ r.period_key, r.state, r.due_on ] }).to eq([ [ "2026-10", :late, Date.new(2026, 11, 20) ], [ "2026-11", :open, Date.new(2026, 12, 20) ] ])
    # December has nothing in it yet, but an entered tax's current period is always listed.
    expect(late.upcoming.sole).to have_attributes(period_key: "2026-12", to_pay_cents: 0, due_on: Date.new(2027, 1, 20))
  end

  it "covers a quarter or a year when that is how often the organization files" do
    schedule!(frequency: "quarterly")
    returns = described_class.new(org, today: Date.new(2026, 11, 12))
    expect(returns.to_file).to be_empty
    expect(returns.upcoming.sole).to have_attributes(period_key: "2026-Q4", period_label: "Q4 2026", to_pay_cents: 820, sales_cents: 8_000, due_on: Date.new(2027, 1, 20))
    expect(returns.find("Sales tax", "2026-10")).to be_nil
    expect(returns.find("Sales tax", "2026-Q4")).to be_present
    expect(returns.find("Somebody else's tax", "2026-Q4")).to be_nil

    org.sales_tax_schedules.sole.update!(frequency: "annual")
    expect(described_class.new(org, today: Date.new(2027, 1, 5)).to_file.sole).to have_attributes(period_key: "2026", to_pay_cents: 820, due_on: Date.new(2027, 1, 20))
  end

  it "counts by the day of the show when the organization's return does" do
    schedule!(basis: "event")
    returns = described_class.new(org, today: Date.new(2026, 12, 20))
    # Both sales were for the December 12 show.
    expect(returns.to_file).to be_empty
    expect(returns.upcoming.sole).to have_attributes(period_key: "2026-12", to_pay_cents: 820)
  end

  it "puts the register's sales tax on the return of the schedule that includes it, or on a tax of its own" do
    lodge = create(:location, organization: org, name: "The Lodge")
    integration = org.integrations.create!(provider: "square", tokens: { "access_token" => "tok" },
                                           settings: { "locations" => [ { "id" => "L1", "name" => "The bar" } ], "location_map" => { "L1" => lodge.id.to_s } })
    integration.register_days.create!(organization: org, location: lodge, external_location_id: "L1", business_date: Date.new(2026, 10, 9),
                                      sales_by_category: { "bar" => 10_000 }, gross_cents: 10_000, tax_cents: 1_025, net_cents: 11_025, orders_count: 12, pulled_at: Time.current)
    SettlementDay.create!(organization: org, date: Date.new(2026, 10, 9), status: "settled")

    # With nothing entered, the register's tax is a tax of its own.
    own = described_class.new(org, today: Date.new(2026, 11, 12))
    expect(own.taxes.map(&:name)).to eq([ "Sales tax", SalesTaxSchedule::REGISTER_NAME ])
    expect(own.to_file.map { |r| [ r.tax_name, r.to_pay_cents ] }).to contain_exactly([ "Sales tax", 410 ], [ SalesTaxSchedule::REGISTER_NAME, 1_025 ])

    # Once a schedule includes the register, it joins that return.
    schedule!(includes_register: true)
    joined = described_class.new(org, today: Date.new(2026, 11, 12))
    expect(joined.taxes.map(&:name)).to eq([ "Sales tax" ])
    october = joined.to_file.sole
    expect(october.to_pay_cents).to eq(1_435)
    expect(october.lines.map { |line| [ line.kind, line.label, line.sales_cents, line.to_pay_cents ] })
      .to eq([ [ :tax, "Sales tax 10.25%", 4_000, 410 ], [ :register, "Your register: The Lodge", 10_000, 1_025 ] ])

    # Marked paid, one payment carries the whole amount, and the books take it out of the tax to pay.
    result = SalesTaxReturnPayment.record!(organization: org, the_return: october, amount_cents: 1_435, paid_on: Date.new(2026, 11, 12), reference: "CONF-1", by: owner)
    expect(result.remittances.map { |r| [ r.rate_bps, r.amount_cents, r.period_start, r.period_end ] }).to eq([ [ 1_025, 1_435, Date.new(2026, 10, 1), Date.new(2026, 10, 31) ] ])
    paid = described_class.new(org, today: Date.new(2026, 11, 12))
    expect(paid.to_file).to be_empty
    expect(paid.find("Sales tax", "2026-10")).to have_attributes(state: :paid, paid_cents: 1_435, reference: "CONF-1", paid_on: Date.new(2026, 11, 12))
  end

  it "lays a year out month by month, newest first" do
    schedule!
    months = described_class.new(org, today: Date.new(2026, 11, 12)).months_of(2026)
    expect(months.map { |first, rows| [ first, rows.map { |tax, lines, the_return| [ tax.name, lines.sum(&:to_pay_cents), the_return.state ] } ] })
      .to eq([ [ Date.new(2026, 11, 1), [ [ "Sales tax", 410, :upcoming ] ] ], [ Date.new(2026, 10, 1), [ [ "Sales tax", 410, :open ] ] ] ])
  end

  describe SalesTaxReturnNotices do
    let(:path) { "/manage/money/taxes/sales-tax/returns/2026-10?tax=Sales+tax" }

    def sweep(year, month, day)
      described_class.sweep(now: Time.zone.local(year, month, day, 9, 30))
    end

    it "notifies the managers once a few days before a return is due, and once on the due day, never an email" do
      schedule!
      # The period isn't over, then it is over but the due date is more than 7 days off.
      expect { sweep(2026, 10, 25) }.not_to change(Notification, :count)
      expect { sweep(2026, 11, 12) }.not_to change(Notification, :count)

      expect { sweep(2026, 11, 13) }.to change(Notification, :count).by(1).and(not_change { ActionMailer::Base.deliveries.size })
      notice = Notification.last
      expect(notice).to have_attributes(user_id: owner.id, organization_id: org.id, kind: "sales_tax_return_due_soon", category: "ticketing_money", path: path,
                                        title: "Sales tax for October 2026 is due Friday, November 20: $4.10 to State Department of Revenue")
      # The same day again, and the days after: nothing more until the due day.
      expect { sweep(2026, 11, 13) }.not_to change(Notification, :count)
      expect { sweep(2026, 11, 16) }.not_to change(Notification, :count)

      expect { sweep(2026, 11, 20) }.to change(Notification, :count).by(1)
      expect(Notification.last).to have_attributes(kind: "sales_tax_return_due_today", title: "Sales tax for October 2026 is due today: $4.10 to State Department of Revenue")
      expect { sweep(2026, 11, 20) }.not_to change(Notification, :count)
      # Once it is overdue, nothing more is sent about it.
      expect { sweep(2026, 11, 21) }.not_to change(Notification, :count)
    end

    it "says nothing about a return that is marked paid, and takes back the notices nobody opened" do
      schedule!
      sweep(2026, 11, 13)
      expect(Notification.where(kind: "sales_tax_return_due_soon").count).to eq(1)

      october = SalesTaxReturns.new(org, today: Date.new(2026, 11, 14)).find("Sales tax", "2026-10")
      SalesTaxReturnPayment.record!(organization: org, the_return: october, amount_cents: 410, paid_on: Date.new(2026, 11, 14), by: owner)
      expect(Notification.where(kind: "sales_tax_return_due_soon")).to be_empty
      expect { sweep(2026, 11, 20) }.not_to change(Notification, :count)
    end

    it "says nothing with reminders off, with no schedule, or to an organization that can't open the page" do
      expect { sweep(2026, 11, 13) }.not_to change(Notification, :count)

      entered = schedule!(reminder_days_before: nil)
      expect { sweep(2026, 11, 13) }.not_to change(Notification, :count)
      expect { sweep(2026, 11, 20) }.not_to change(Notification, :count)

      entered.update!(reminder_days_before: 7)
      allow_any_instance_of(Organization).to receive(:feature_available?).and_return(false)
      expect { sweep(2026, 11, 20) }.not_to change(Notification, :count)
    end

    it "goes by the schedule as it is now when the due day changes" do
      entered = schedule!
      sweep(2026, 11, 13)
      entered.update!(due_day: 25)

      # The earlier notice was sent once; the due-day notice follows the new date.
      expect { sweep(2026, 11, 20) }.not_to change(Notification, :count)
      expect { sweep(2026, 11, 25) }.to change(Notification, :count).by(1)
      expect(Notification.last.title).to eq("Sales tax for October 2026 is due today: $4.10 to State Department of Revenue")
    end
  end
end
