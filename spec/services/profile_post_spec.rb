# frozen_string_literal: true

require "rails_helper"

# What a performer's "My shows this month" post is made from: the month, the
# dates they are cast in that month from today on, and their pictures.
RSpec.describe ProfilePost do
  let(:org) { create(:organization, :pro, name: "Blue Room Theater", time_zone: "Central Time (US & Canada)") }
  let(:production) { create(:production, organization: org, name: "The Friday Showcase") }
  let(:person) { create(:person, name: "Dana Morris", headline: "Comic and host", public_key: "danamorris") }
  let(:host) { create(:role, production: production, name: "Host") }
  let(:now) { Time.utc(2026, 12, 14, 18, 0) }

  def date!(time, role: host, of: production, finalized: true, **attributes)
    create(:show, production: of, date_and_time: time, public_profile_visible: true, **attributes).tap do |show|
      create(:show_person_role_assignment, show: show, assignable: person, role: role)
      show.finalize_casting! if finalized
    end
  end

  def post(month: nil) = described_class.new(person, month: month, at: now, address: "cocoscout.com/danamorris", link: "https://cocoscout.com/danamorris")

  around { |example| travel_to(now) { example.run } }

  it "offers this month and the next, and takes nothing else for a month" do
    expect(post.months).to eq([ Date.new(2026, 12, 1), Date.new(2027, 1, 1) ])
    expect(post.month_name).to eq("December")
    expect(post(month: "2027-01").month_name).to eq("January")
    expect(post(month: "2027-01").other_month).to eq(Date.new(2026, 12, 1))
    expect(post(month: "2031-06").month_name).to eq("December")
  end

  it "lists the month's dates from today on, soonest first, each on the venue's own clock" do
    date!(Time.utc(2026, 12, 3, 2, 0))
    late = date!(Time.utc(2026, 12, 20, 4, 30))
    friday = date!(Time.utc(2026, 12, 19, 2, 0))
    # 1:00 on January 1 in UTC is 7 PM on December 31 in Chicago.
    eve = date!(Time.utc(2027, 1, 1, 1, 0))
    january = date!(Time.utc(2027, 1, 9, 2, 0))

    expect(post.entries.map(&:show)).to eq([ friday, late, eve ])
    expect(post.data[:dates].map { |date| date.slice(:day, :weekday, :time) }).to eq(
      [ { day: 18, weekday: "Fri", time: "8 PM" }, { day: 19, weekday: "Sat", time: "10:30 PM" }, { day: 31, weekday: "Thu", time: "7 PM" } ]
    )
    expect(post(month: "2027-01").entries.map(&:show)).to eq([ january ])
  end

  it "gives each date its show, where, and when, and never the role" do
    location = create(:location, organization: org, name: "Blue Room Theater")
    first = date!(Time.utc(2026, 12, 19, 2, 0), location: location)
    create(:show_person_role_assignment, show: first, assignable: person, role: create(:role, production: production, name: "Closer"))

    one = post.data[:dates].sole

    expect(one).to eq(key: "show-#{first.id}", day: 18, weekday: "Fri", title: "The Friday Showcase", venue: "Blue Room Theater", time: "8 PM", from: "You are cast")
    expect(post.data.to_json).not_to include("Host", "Closer")
  end

  it "lists what their public profile would, whatever their own switch for coming dates says" do
    shown = date!(Time.utc(2026, 12, 19, 2, 0))
    date!(Time.utc(2026, 12, 20, 2, 0), finalized: false)
    date!(Time.utc(2026, 12, 21, 2, 0), of: create(:production, organization: org, show_cast_members: false))
    person.update!(coming_dates_visible: false)

    expect(ProfileComingDates.for(person)).to be_empty
    expect(post.entries.map(&:show)).to eq([ shown ])
  end

  it "leaves out a date they hid" do
    shown = date!(Time.utc(2026, 12, 19, 2, 0))
    hidden = date!(Time.utc(2026, 12, 20, 2, 0))
    person.profile_hidden_dates.create!(show: hidden)

    expect(post.entries.map(&:show)).to eq([ shown ])
  end

  it "gives the script the month's shape, their name, and their address" do
    expect(post.data).to include(person: person.id, month: "December", month_key: "2026-12", month_number: 12, year: 2026, days: 31,
                                 first_weekday: 2, first_day: 14, name: "Dana Morris", headline: "Comic and host",
                                 address: "cocoscout.com/danamorris", link: "https://cocoscout.com/danamorris", dates: [], pictures: [])
    expect(post(month: "2027-01").data).to include(first_day: 1, first_weekday: 5)
  end

  it "writes the hour as a poster does" do
    expect(described_class.clock(Time.utc(2026, 12, 18, 20, 0))).to eq("8 PM")
    expect(described_class.clock(Time.utc(2026, 12, 18, 10, 30))).to eq("10:30 AM")
  end
end
