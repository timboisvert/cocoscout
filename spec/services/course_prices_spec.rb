# frozen_string_literal: true

require "rails_helper"

# A course's regular price and its prices by period, and a run's own
# (CoursePrices, CourseSetup, CoursePricePeriod).
RSpec.describe CoursePrices do
  let(:org) { create(:organization, time_zone: "Central Time (US & Canada)") }
  let(:course) { create(:production, organization: org, name: "Improv 101", production_type: "course") }
  let(:run) { create(:course_offering, production: course, title: "Improv 101", price_cents: 29_900, capacity: 12) }
  let!(:first_class) { create(:show, production: course, course_offering: run, event_type: "class", date_and_time: Time.zone.local(2027, 3, 16, 19, 0)) }
  let(:user) { create(:user) }
  let!(:person) { create(:person, user: user, email: user.email_address) }

  before { travel_to Time.zone.local(2027, 2, 1, 12, 0) }

  it "charges the regular price outside every period, and a period's price on its days, by the organization's own calendar" do
    expect(described_class.current(run).to_h).to include(price_cents: 29_900, name: nil, period: nil)

    early = CoursePricePeriod.create!(production: course, name: "Early bird", price_cents: 24_900, ends_days_before: 14)
    # A second period with no first day of its own holds from the day after the one before it.
    last_weeks = CoursePricePeriod.create!(production: course, price_cents: 32_900, ends_days_before: 0)

    price = described_class.current(run)
    expect([ price.price_cents, price.name, price.last_day, price.regular_cents, price.period? ]).to eq([ 24_900, "Early bird", Date.new(2027, 3, 2), 29_900, true ])
    expect(run.current_price_cents).to eq(24_900)
    expect(described_class.schedule(run).map { |row| [ row.period, row.last_day ] }).to eq([ [ early, Date.new(2027, 3, 2) ], [ last_weeks, Date.new(2027, 3, 16) ] ])

    # The last day counts whole, in the organization's time zone (11:30 PM Central on March 2 is March 3 in UTC).
    travel_to Time.find_zone("Central Time (US & Canada)").local(2027, 3, 2, 23, 30)
    expect(described_class.current(run).price_cents).to eq(24_900)
    travel_to Time.find_zone("Central Time (US & Canada)").local(2027, 3, 3, 0, 5)
    expect(described_class.current(run).to_h).to include(price_cents: 32_900, name: nil)
    travel_to Time.zone.local(2027, 3, 17, 12, 0)
    expect(described_class.current(run).price_cents).to eq(29_900)
  end

  # Tim, 2026-12-10: "if we run another run, I don't want it to say January
  # third, it should be like April".
  it "ends a course's period a number of days before each run's own first session, never on a date" do
    described_class.save!(course, { name: "Early bird", price_cents: 24_900, ends_days_before: 28 })
    spring = create(:course_offering, production: course, title: "Improv 101", price_cents: 29_900, capacity: 12)
    create(:show, production: course, course_offering: spring, event_type: "class", date_and_time: Time.zone.local(2027, 6, 15, 19, 0))
    expect([ run, spring ].map { |r| described_class.schedule(r).sole.last_day }).to eq([ Date.new(2027, 2, 16), Date.new(2027, 5, 18) ])
    expect(described_class.runs_using(course).map(&:last)).to eq([ Date.new(2027, 3, 16), Date.new(2027, 6, 15) ])
    expect(described_class.rule_words(CoursePricePeriod.of_course(course.id).sole)).to eq("Ends 28 days before each run's first session")

    expect(described_class.save!(course, { price_cents: 100, ends_on: Date.new(2027, 3, 1) }).error).to eq("Enter how many days before the first session this price ends.")
    expect(described_class.save!(course, { price_cents: 100, starts_on: Date.new(2027, 2, 1), ends_days_before: 7 }).error).to eq("A course's price has no first day of its own.")
    # Two of a course's periods are steps: only the same last day is a clash.
    expect(described_class.save!(course, { name: "Second step", price_cents: 27_900, ends_days_before: 7 })).to be_ok
    expect(described_class.save!(course, { price_cents: 100, ends_days_before: 7 }).error).to eq("Second step already ends on that day. Two prices can't end on the same day.")
    travel_to Time.zone.local(2027, 2, 20, 12, 0)
    expect(described_class.current(run).price_cents).to eq(27_900)
    expect(described_class.current(spring).price_cents).to eq(24_900)

    # A run's own price can end on a date.
    spring.update!(own_prices: true)
    expect(described_class.save!(spring, { name: "Friends", price_cents: 19_900, ends_on: Date.new(2027, 4, 1) })).to be_ok
    expect(described_class.current(spring).to_h).to include(price_cents: 19_900, last_day: Date.new(2027, 4, 1))
  end

  it "holds a registration at the price of the day, with its name, and keeps it when the period ends before they pay" do
    central = Time.find_zone("Central Time (US & Canada)")
    CoursePricePeriod.create!(production: course, name: "Early bird", price_cents: 24_900, ends_days_before: 43)
    travel_to central.local(2027, 2, 1, 23, 55)
    registration = CourseCheckout.start!(offering: run, user: user)
    expect([ registration.amount_cents, registration.price_name ]).to eq([ 24_900, "Early bird" ])

    travel_to central.local(2027, 2, 2, 0, 2)
    expect(run.current_price_cents).to eq(29_900)
    expect(CourseCheckout.start!(offering: run, user: user)).to eq(registration)
    expect(registration.reload.amount_cents).to eq(24_900)

    # A hold that ran out starts again at the price of the day.
    travel_to central.local(2027, 2, 2, 0, 30)
    again = CourseCheckout.start!(offering: run, user: user)
    expect(registration.reload).to be_expired
    expect([ again.amount_cents, again.price_name ]).to eq([ 29_900, nil ])
  end

  it "never lets two periods cover the same day: an overlap is refused, and a period inside another splits it once confirmed" do
    # A run's own prices: only they have first days and dates to overlap.
    run.update!(own_prices: true)
    early = described_class.save!(run, { name: "Early bird", price_cents: 24_900, starts_on: Date.new(2027, 2, 1), ends_on: Date.new(2027, 3, 2) }).period
    expect(early).to be_persisted

    clash = described_class.save!(run, { name: "Spring sale", price_cents: 19_900, starts_on: Date.new(2027, 2, 20), ends_on: Date.new(2027, 3, 10) })
    expect(clash.ok?).to be(false)
    expect(clash.error).to include("These days overlap Early bird", "Two prices can't cover the same day.")

    inside = { name: "Flash sale", price_cents: 19_900, starts_on: Date.new(2027, 2, 10), ends_on: Date.new(2027, 2, 12) }
    asked = described_class.save!(run, inside)
    expect(asked.ok?).to be(false)
    expect(asked.split).to eq("Early bird covers these days. Adding this price splits it in two: Early bird through Tuesday, February 9, and again from Saturday, February 13.")
    expect(CoursePricePeriod.count).to eq(1)

    expect(described_class.save!(run, inside, split: true)).to be_ok
    rows = run.price_periods.order(:ends_on).map { |p| [ p.name, p.price_cents, p.starts_on, p.ends_on ] }
    expect(rows).to eq([ [ "Early bird", 24_900, Date.new(2027, 2, 1), Date.new(2027, 2, 9) ],
                         [ "Flash sale", 19_900, Date.new(2027, 2, 10), Date.new(2027, 2, 12) ],
                         [ "Early bird", 24_900, Date.new(2027, 2, 13), Date.new(2027, 3, 2) ] ])

    # A period counted in days before the first session is checked on the day it lands for the run.
    counted = described_class.save!(run, { name: "Two weeks out", price_cents: 27_900, starts_on: Date.new(2027, 2, 25), ends_days_before: 7 })
    expect(counted.error).to include("These days overlap Early bird")
  end

  it "needs a price, and a last day given one way" do
    expect(described_class.save!(course, { price_cents: 100 }).error).to eq("Choose the last day of this price.")
    expect(described_class.save!(run, { price_cents: 100, starts_on: Date.new(2027, 3, 5), ends_on: Date.new(2027, 3, 1) }).error).to eq("The last day is before the first day.")
  end

  describe "the course's prices and seats, and a run's own" do
    it "gives the course its first run's price, seats, and early price, counted in days so it lands right for every run" do
      CourseSetup.adopt_run!(run, early_price_cents: 24_900, early_days_before: 14)
      setup = course.reload.course_setup
      expect([ setup.price_cents, setup.capacity ]).to eq([ 29_900, 12 ])
      expect(CoursePricePeriod.of_course(course.id).sole.attributes.slice("name", "price_cents", "ends_days_before", "ends_on"))
        .to eq("name" => "Early bird", "price_cents" => 24_900, "ends_days_before" => 14, "ends_on" => nil)
      expect([ run.reload.own_prices?, run.own_capacity? ]).to eq([ false, false ])

      # A later run entered the same way uses the course's; one that differs keeps its own.
      same = create(:course_offering, production: course, price_cents: 29_900, capacity: 12)
      create(:show, production: course, course_offering: same, event_type: "class", date_and_time: Time.zone.local(2027, 6, 15, 19, 0))
      CourseSetup.adopt_run!(same, early_price_cents: 24_900, early_days_before: 14)
      expect([ same.reload.own_prices?, same.current_price.last_day ]).to eq([ false, Date.new(2027, 6, 1) ])

      other = create(:course_offering, production: course, price_cents: 34_900, capacity: 8)
      create(:show, production: course, course_offering: other, event_type: "class", date_and_time: Time.zone.local(2027, 9, 14, 19, 0))
      CourseSetup.adopt_run!(other, early_price_cents: 27_900, early_days_before: 25)
      expect([ other.reload.own_prices?, other.own_capacity?, other.current_price.price_cents, other.current_price.last_day ]).to eq([ true, true, 27_900, Date.new(2027, 8, 20) ])
    end

    it "carries a change to the course's price and seats to every live run without its own, and to no other" do
      setup = CourseSetup.ensure!(course.tap { run })
      own = create(:course_offering, production: course, price_cents: 19_900, capacity: 6, own_prices: true, own_capacity: true)
      done = create(:course_offering, production: course, price_cents: 29_900, capacity: 12, status: :completed)

      setup.update!(price_cents: 31_900, capacity: 14)
      expect([ run.reload.price_cents, run.capacity ]).to eq([ 31_900, 14 ])
      expect([ own.reload.price_cents, own.capacity ]).to eq([ 19_900, 6 ])
      expect([ done.reload.price_cents, done.capacity ]).to eq([ 29_900, 12 ])
    end

    it "reads who pays the fees from the run, then the course, then Courses settings" do
      setup = CourseSetup.ensure!(course.tap { run })
      expect(run.effective_fee_mode).to eq("buyer")
      org.update!(course_fee_mode: "org")
      expect(run.reload.effective_fee_mode).to eq("org")
      setup.update!(fee_mode: "buyer")
      expect(run.reload.effective_fee_mode).to eq("buyer")
      run.update!(fee_mode: "org")
      expect(run.effective_fee_mode).to eq("org")
    end

    it "gives a course made before this its latest run's price and seats, and leaves a run that differs its own" do
      older = create(:course_offering, production: course, price_cents: 25_000, capacity: 10, created_at: 1.year.ago)
      setup = CourseSetup.ensure!(course.tap { run })
      expect([ setup.price_cents, setup.capacity ]).to eq([ 29_900, 12 ])
      expect([ older.reload.own_prices?, older.own_capacity?, older.price_cents ]).to eq([ true, true, 25_000 ])
      expect(run.reload.own_prices?).to be(false)
    end
  end
end
