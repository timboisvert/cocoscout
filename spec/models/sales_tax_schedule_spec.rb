# frozen_string_literal: true

require "rails_helper"

# Where and when an organization pays one sales tax, and the periods its
# returns cover (Tim, 2026-11-28).
RSpec.describe SalesTaxSchedule do
  let(:org) { create(:organization) }
  let(:schedule) { org.sales_tax_schedules.new(tax_name: "Sales tax", agency_name: "State Department of Revenue", frequency: "monthly", due_day: 20) }

  it "works out when a return is due: the due day in the month after the period ends, or that month's last day" do
    expect(schedule.due_on(Date.new(2026, 10, 31))).to eq(Date.new(2026, 11, 20))
    schedule.due_day = 31
    expect(schedule.due_on(Date.new(2027, 1, 31))).to eq(Date.new(2027, 2, 28))
    schedule.assign_attributes(frequency: "quarterly", due_day: 20)
    expect(schedule.due_on(Date.new(2026, 12, 31))).to eq(Date.new(2027, 1, 20))
    expect(schedule.due_words).to eq("The 20th of the month after the quarter ends")
  end

  it "takes only a web address to open, a real due day, and a real number of days" do
    expect(schedule).to be_valid
    schedule.filing_url = "javascript:alert(1)"
    expect(schedule).not_to be_valid
    schedule.filing_url = "https://tax.example.gov/file"
    expect(schedule).to be_valid
    schedule.due_day = 32
    expect(schedule).not_to be_valid
    schedule.assign_attributes(due_day: 20, reminder_days_before: 0)
    expect(schedule).not_to be_valid
    schedule.reminder_days_before = nil
    expect(schedule).to be_valid
    expect(schedule.reminder?).to be(false)
    schedule.agency_name = " "
    expect(schedule).not_to be_valid
  end

  it "lets one schedule, and only one, include the register's sales tax" do
    schedule.update!(includes_register: true)
    other = org.sales_tax_schedules.new(tax_name: "City tax", agency_name: "City", frequency: "monthly", due_day: 15, includes_register: true)
    expect(other).not_to be_valid
    expect(other.errors.full_messages.to_sentence).to include("already part of Sales tax")
    # The register's own schedule always includes it.
    own = create(:organization).sales_tax_schedules.create!(tax_name: SalesTaxSchedule::REGISTER_NAME, agency_name: "State", frequency: "monthly", due_day: 20)
    expect(own.includes_register).to be(true)
  end

  it "notes each reminder once per return" do
    schedule.save!
    expect(schedule.reminded?(Date.new(2026, 10, 1), "sales_tax_return_due_soon")).to be(false)
    schedule.note_reminder!(Date.new(2026, 10, 1), "sales_tax_return_due_soon", on: Date.new(2026, 11, 13))
    expect(schedule.reload.reminded?(Date.new(2026, 10, 1), "sales_tax_return_due_soon")).to be(true)
    expect(schedule.reminded?(Date.new(2026, 10, 1), "sales_tax_return_due_today")).to be(false)
    expect(schedule.reminded?(Date.new(2026, 11, 1), "sales_tax_return_due_soon")).to be(false)
  end

  describe SalesTaxPeriod do
    it "reads a period from its key, only for a tax filed that often" do
      month = SalesTaxPeriod.parse("2026-10", "monthly")
      expect(month).to have_attributes(from: Date.new(2026, 10, 1), to: Date.new(2026, 10, 31), key: "2026-10", label: "October 2026", frequency: "monthly")
      quarter = SalesTaxPeriod.parse("2026-Q4", "quarterly")
      expect(quarter).to have_attributes(from: Date.new(2026, 10, 1), to: Date.new(2026, 12, 31), key: "2026-Q4", label: "Q4 2026", frequency: "quarterly")
      expect(quarter.months).to eq([ Date.new(2026, 10, 1), Date.new(2026, 11, 1), Date.new(2026, 12, 1) ])
      year = SalesTaxPeriod.parse("2026", "annual")
      expect(year).to have_attributes(from: Date.new(2026, 1, 1), to: Date.new(2026, 12, 31), key: "2026", label: "2026")
      expect(year.following.key).to eq("2027")
      expect(month.following.key).to eq("2026-11")

      expect(SalesTaxPeriod.parse("2026-Q4", "monthly")).to be_nil
      expect(SalesTaxPeriod.parse("2026-10", "quarterly")).to be_nil
      expect(SalesTaxPeriod.parse("2026-13", "monthly")).to be_nil
      expect(SalesTaxPeriod.parse("../../etc", "monthly")).to be_nil
    end
  end
end
