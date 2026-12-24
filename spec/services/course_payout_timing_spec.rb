# frozen_string_literal: true

require "rails_helper"

# When a run is paid out (Tim, 2026-12-24): after each session by default,
# or when the run is over. After each session, each session's share is a
# further payout; a refund takes from what is still to be paid; and someone
# who registers after sessions have met is earned across the ones left.
RSpec.describe CoursePayoutTiming do
  let(:org) { create(:organization, :pro) }
  let(:production) { create(:production, organization: org, production_type: "course") }
  let(:offering) { create(:course_offering, production: production, price_cents: 10_000) }
  let(:instructor) { create(:person) }
  let(:start) { Time.zone.local(2027, 3, 1, 18, 0) }
  # Four weekly sessions, an hour each.
  let!(:sessions) do
    4.times.map { |i| create(:show, production: production, course_offering_id: offering.id, date_and_time: start + i.weeks, duration_minutes: 60) }
  end

  def register(at:, cents: 10_000, fee: 0)
    create(:course_registration, course_offering: offering, amount_cents: cents, cocoscout_fee_cents: fee, status: "confirmed", paid_at: at, registered_at: at)
  end

  def calculator = CoursePayoutCalculator.new(offering.reload)
  def after_session(number) = start + (number - 1).weeks + 2.hours

  it "starts every course on after each session, and a run can have its own" do
    expect(CourseSetup.ensure!(production).payout_timing).to eq("each_session")
    expect(described_class.each_session?(offering)).to be(true)

    offering.update!(payout_timing: "run_end")
    expect(described_class.each_session?(offering)).to be(false)
  end

  it "only pays in parts a run with more than one session" do
    sessions.last(3).each(&:destroy)
    expect(described_class.each_session?(offering.reload)).to be(false)
  end

  describe "what a run has earned" do
    it "is each registration spread evenly across the run's sessions" do
      register(at: start - 1.week, fee: 400)

      expect(CourseRunEarned.new(offering, as_of: start - 1.day).net_cents).to eq(0)
      expect(CourseRunEarned.new(offering, as_of: after_session(1)).net_cents).to eq(2400)
      expect(CourseRunEarned.new(offering, as_of: after_session(3)).net_cents).to eq(7200)
      expect(CourseRunEarned.new(offering, as_of: after_session(4)).net_cents).to eq(9600)
    end

    it "spreads a late registration across the sessions that were left" do
      register(at: after_session(2)) # two sessions already over

      expect(CourseRunEarned.new(offering, as_of: after_session(2) + 1.hour).net_cents).to eq(0)
      expect(CourseRunEarned.new(offering, as_of: after_session(3)).net_cents).to eq(5000)
      expect(CourseRunEarned.new(offering, as_of: after_session(4)).net_cents).to eq(10_000)
    end

    it "is nothing for a refunded registration" do
      kept = register(at: start - 1.week)
      gone = register(at: start - 1.week)
      expect(CourseRunEarned.new(offering, as_of: after_session(2)).net_cents).to eq(10_000)

      gone.update!(status: "refunded", refunded_at: after_session(2))
      expect(CourseRunEarned.new(offering, as_of: after_session(2)).net_cents).to eq(5000)
      expect(kept.reload).to be_confirmed
    end
  end

  describe "paying a run in parts" do
    before { offering.course_offering_instructors.create!(person: instructor, payout_type: "percentage", payout_percentage: 50) }

    def pay!(payout)
      payout.line_items.each { |line| line.update!(paid_at: Time.current, manually_paid: true) }
      payout.update!(status: "paid", paid_at: Time.current)
    end

    it "pays each session's share as a further payout" do
      register(at: start - 1.week)
      register(at: start - 1.week)

      travel_to(after_session(1)) do
        first = calculator.calculate!
        expect(first.net_revenue_cents).to eq(5000)
        expect(first.line_items.sum(:amount_cents)).to eq(2500)
        expect(described_class.unpaid_cents(offering.reload)).to eq(5000)
        pay!(first)
        expect(described_class.unpaid_cents(offering.reload)).to eq(0)
        expect(calculator.advance!).to eq(first) # nothing more until a session ends
      end

      travel_to(after_session(3)) do
        second = calculator.advance!
        expect(second.part_number).to eq(2)
        expect(second.net_revenue_cents).to eq(10_000)
        expect(second.line_items.sum(:amount_cents)).to eq(5000)
        pay!(second)
      end

      travel_to(after_session(4)) do
        last = calculator.advance!
        expect(last.part_number).to eq(3)
        expect(last.net_revenue_cents).to eq(5000)
        expect(offering.reload.course_offering_payouts.sum(:net_revenue_cents)).to eq(20_000)
        expect(CourseOfferingPayoutLineItem.where(course_offering_payout_id: offering.course_offering_payouts.select(:id)).sum(:amount_cents)).to eq(10_000)
      end
    end

    it "lets an unpaid part grow as sessions end" do
      register(at: start - 1.week)

      travel_to(after_session(1)) { expect(calculator.calculate!.net_revenue_cents).to eq(2500) }
      travel_to(after_session(2)) do
        part = calculator.advance!
        expect(part.part_number).to eq(1)
        expect(part.net_revenue_cents).to eq(5000)
        expect(part.line_items.sum(:amount_cents)).to eq(2500)
      end
    end

    it "takes a refund from what is still to be paid" do
      register(at: start - 1.week)
      gone = register(at: start - 1.week)

      travel_to(after_session(2)) { pay!(calculator.calculate!) } # $100.00 earned and paid, $50.00 to the instructor

      travel_to(after_session(3)) do
        gone.update!(status: "refunded", refunded_at: Time.current)
        # One student, three sessions: $75.00 earned, and $100.00 already paid.
        expect(described_class.unpaid_cents(offering.reload)).to eq(-2500)
        expect(calculator.advance!.part_number).to eq(1)
      end

      travel_to(after_session(4)) do
        # $100.00 earned in all, and $100.00 already paid: nothing more.
        expect(described_class.unpaid_cents(offering.reload)).to eq(0)
        expect(calculator.advance!.part_number).to eq(1)
      end
    end

    it "pays an amount for the whole run by the session" do
      offering.course_offering_instructors.first.update!(payout_type: "flat", payout_cents: 8000, payout_percentage: nil)
      register(at: start - 1.week)

      travel_to(after_session(1)) { expect(calculator.calculate!.line_items.sum(:amount_cents)).to eq(2000) }
      travel_to(after_session(4)) { expect(calculator.advance!.line_items.sum(:amount_cents)).to eq(8000) }
    end

    it "pays a date's own instructor once that date has ended" do
      guest = create(:person)
      ShowInstructor.create!(show: sessions[2], person: guest, pay_cents: 15_000)
      register(at: start - 1.week)
      session_lines = ->(payout) { payout.line_items.select { |line| line.calculation_details["type"] == "session_instructor" }.sum(&:amount_cents) }

      travel_to(after_session(1)) { expect(session_lines.call(calculator.calculate!)).to eq(0) }
      travel_to(after_session(3)) { expect(session_lines.call(calculator.advance!.reload)).to eq(15_000) }
    end

    it "leaves a payout from before the setting whole once something of it has moved" do
      register(at: start - 1.week)
      offering.update!(payout_timing: "run_end")
      whole = travel_to(start - 1.day) { calculator.calculate! }
      whole.line_items.first.update!(paid_at: Time.current, manually_paid: true)
      offering.update!(payout_timing: nil)

      travel_to(after_session(1)) do
        calculator.resync!
        expect(whole.reload.net_revenue_cents).to eq(10_000)
        expect(whole.line_items.sum(:amount_cents)).to eq(5000)
      end
    end

    it "pays the whole run once when the run is set to when it is over" do
      offering.update!(payout_timing: "run_end")
      register(at: start - 1.week)

      travel_to(after_session(1)) do
        payout = calculator.calculate!
        expect(payout.net_revenue_cents).to eq(10_000)
        expect(payout.earned_through_at).to be_nil
        expect(described_class.ready?(offering.reload)).to be(false)
      end
      travel_to(after_session(4)) { expect(described_class.ready?(offering.reload)).to be(true) }
    end
  end
end
