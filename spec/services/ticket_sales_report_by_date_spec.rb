# frozen_string_literal: true

require "rails_helper"

# Ticket sales a day, a week, or a month at a time, with the money: by the
# day each sale was made or the day of its show. Sales are before tax and
# fees, Tax is its own figure and never in what the organization keeps, and
# the rows add up to the period's totals (so this agrees with "by show" and
# with the Sales tax page).
RSpec.describe TicketSalesReport, "by date" do
  let(:org) { create(:organization, :pro) }
  let(:production) { create(:production, organization: org, name: "Rising Stars") }
  let(:month) { Time.zone.local(2026, 11, 1, 9) }
  let(:show_day) { Time.zone.local(2026, 11, 27, 19, 30) }
  let(:listing) { create(:ticket_listing, organization: org, show: create(:show, production: production, date_and_time: show_day)) }
  let!(:general) { listing.ticket_tiers.create!(name: "General", price_cents: 2_000, quantity: 60) }

  before do
    TicketingProfile.for(org).update!(enabled: true)
    TicketTaxSetting.save!(org, name: "Sales tax", percent: "10.25", mode: "added")
    open_every_door!
  end

  def buy(count, at:)
    travel_to(at) do
      order = TicketCheckout.start!(listing: listing, quantities: { general.id.to_s => count.to_s })
      order.update!(buyer_name: "Avery Buyer", buyer_email: "avery@example.com")
      TicketOrderSettlement.settle!(order, payment_intent_id: "pi_#{order.id}", charge_id: "ch_#{order.id}")
      order
    end
  end

  def report(**options)
    described_class.new(org, from: Date.new(2026, 11, 1), to: Date.new(2026, 11, 30), **options)
  end

  it "gives each day its orders, tickets, sales, tax, fees, refunds, and what the organization keeps" do
    first = buy(2, at: Time.zone.local(2026, 11, 3, 12))
    buy(1, at: Time.zone.local(2026, 11, 3, 18))
    # From here the organization absorbs the fees, so they come out of its sales.
    listing.update!(fee_mode: "org")
    buy(3, at: Time.zone.local(2026, 11, 12, 12))
    travel_to(Time.zone.local(2026, 11, 12, 20)) do
      TicketComps.give!(listing, [ TicketComps::Guest.new(name: "Walter", email: nil, tier: general, quantity: 2) ], by: create(:user))
    end
    allow(Stripe::Refund).to receive(:create).and_return(double(id: "re_1"))
    travel_to(Time.zone.local(2026, 11, 13, 12)) { TicketOrderRefund.issue!(first, ticket_ids: [ first.tickets.first.id ], outside_policy: true) }

    travel_to(Time.zone.local(2026, 11, 30, 12)) do
      days = report.by_date("day")
      expect(days.size).to eq(30)
      third = days.find { |row| row.from == Date.new(2026, 11, 3) }
      # Two orders that day; one of its three tickets was refunded since.
      expect([ third.orders, third.tickets, third.comps, third.gross_cents ]).to eq([ 2, 2, 0, 4_000 ])
      # Those buyers paid the fees on top, so none came out of the sales
      # but what the refund gave back of them, less our fee that we waived.
      refund = TicketRefund.sole
      expect(third.fee_cents).to eq(refund.fees_cents - refund.platform_fee_waived_cents)
      expect(third.net_cents).to eq(third.gross_cents - third.fee_cents)
      expect(third.refunded_cents).to eq(TicketRefund.sole.amount_cents)
      twelfth = days.find { |row| row.from == Date.new(2026, 11, 12) }
      expect([ twelfth.orders, twelfth.tickets, twelfth.comps, twelfth.gross_cents ]).to eq([ 1, 3, 2, 6_000 ])
      # 10.25% on $60.00, in its own figure; what the organization keeps is
      # the sales less the fees that came out of them, without the tax.
      expect(twelfth.tax_cents).to eq(615)
      expect(twelfth.fee_cents).to be_positive
      expect(twelfth.net_cents).to eq(twelfth.gross_cents - twelfth.fee_cents)
      expect(days.find { |row| row.from == Date.new(2026, 11, 4) }.then { |row| [ row.orders, row.tickets, row.gross_cents ] }).to eq([ 0, 0, 0 ])

      # The days add up to the period, and the tax to the Sales tax page's.
      s = report.summary
      %i[orders tickets comps gross_cents product_cents tax_cents refunded_cents net_cents].each do |figure|
        expect(days.sum(&figure)).to eq(s.public_send(figure)), "expected the days' #{figure} to add up"
      end
      expect(days.sum(&:fee_cents)).to eq(report.total_fee_cents)
      expect(s.tax_cents).to eq(TicketTaxReport.new(org, from: Date.new(2026, 11, 1), to: Date.new(2026, 11, 30), kind: "tickets").total_net_cents)
      expect(report.by_day[Date.new(2026, 11, 3).iso8601]).to eq(2)
    end
  end

  it "adds the days up by week, starting on Sunday, and by month, cut to the period" do
    buy(2, at: Time.zone.local(2026, 11, 3, 12))
    buy(1, at: Time.zone.local(2026, 11, 7, 12))
    buy(3, at: Time.zone.local(2026, 11, 8, 12))
    buy(1, at: Time.zone.local(2026, 10, 30, 12))

    travel_to(Time.zone.local(2026, 11, 30, 12)) do
      weeks = report.by_date("week")
      # November 1, 2026 is a Sunday: five weeks, the last one cut at the 30th.
      expect(weeks.map { |row| [ row.from.day, row.to.day ] }).to eq([ [ 1, 7 ], [ 8, 14 ], [ 15, 21 ], [ 22, 28 ], [ 29, 30 ] ])
      expect(weeks.map(&:tickets)).to eq([ 3, 3, 0, 0, 0 ])
      expect(weeks.first.gross_cents).to eq(6_000)

      months = described_class.new(org, from: Date.new(2026, 10, 15), to: Date.new(2026, 11, 30)).by_date("month")
      expect(months.map { |row| [ row.from, row.to, row.tickets ] })
        .to eq([ [ Date.new(2026, 10, 15), Date.new(2026, 10, 31), 1 ], [ Date.new(2026, 11, 1), Date.new(2026, 11, 30), 6 ] ])

      # By the day of the show: every sale lands on the night it is for.
      by_show_day = report(basis: "event").by_date("day")
      expect(by_show_day.find { |row| row.from == show_day.to_date }.tickets).to eq(7)
      expect(by_show_day.sum(&:tickets)).to eq(7)
      # A word that is not a way to add up reads as "day".
      expect(report.by_date("hour").size).to eq(30)
    end
  end
end
