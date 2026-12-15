# frozen_string_literal: true

require "rails_helper"

# The dates on a performer's own page ("Upcoming shows"), read from the
# casting: which ones are listed, and where each one's tickets are.
RSpec.describe ProfileComingDates do
  let(:org) { create(:organization, :pro, name: "Blue Room Theater") }
  let(:production) { create(:production, organization: org, name: "The Friday Showcase") }
  let(:person) { create(:person, name: "Dana Morris") }
  let(:show) { create(:show, production: production, date_and_time: 5.days.from_now, public_profile_visible: true) }
  let(:host) { create(:role, production: production, name: "Host") }

  def cast!(in_show = show, role: host, who: person)
    create(:show_person_role_assignment, show: in_show, assignable: who, role: role)
  end

  def dates = described_class.for(person)

  it "lists a date once its cast is finalized, with the role" do
    cast!
    expect(dates).to be_empty

    show.finalize_casting!

    expect(dates.map(&:show)).to eq([ show ])
    expect(dates.first.name).to eq("The Friday Showcase")
    expect(dates.first.role_names).to eq([ "Host" ])
  end

  it "lists a date whose cast isn't finalized for the one person who was notified" do
    cast!
    other = create(:person)
    cast!(who: other, role: create(:role, production: production, name: "Comic"))
    ShowCastNotification.create!(show: show, assignable: person, role: host, notification_type: :cast, notified_at: Time.current)

    expect(dates.map(&:show)).to eq([ show ])
    expect(described_class.for(other)).to be_empty
  end

  it "lists one date once for someone cast in two roles, soonest first, and leaves none off" do
    cast!
    cast!(role: create(:role, production: production, name: "Closer"))
    show.finalize_casting!
    later = (1..12).map do |n|
      create(:show, production: production, date_and_time: (10 + n).days.from_now, public_profile_visible: true).tap do |date|
        cast!(date)
        date.finalize_casting!
      end
    end

    # "Show all dates" is under the first three, so it has to be all of them.
    expect(dates.size).to eq(13)
    expect(dates.first.show).to eq(show)
    expect(dates.first.role_names).to eq(%w[Host Closer])
    expect(dates.map(&:show)).to include(later.last)
  end

  it "leaves out a date that has passed or was canceled" do
    past = create(:show, production: production, date_and_time: 2.days.ago, public_profile_visible: true)
    canceled = create(:show, production: production, date_and_time: 3.days.from_now, public_profile_visible: true, canceled: true)
    [ past, canceled ].each do |date|
      cast!(date)
      date.finalize_casting!
    end

    expect(dates).to be_empty
  end

  it "leaves out a date the organization doesn't show publicly, and a production that hides its cast" do
    cast!
    show.finalize_casting!
    show.update!(public_profile_visible: false)
    expect(dates).to be_empty

    show.update!(public_profile_visible: true)
    production.update!(show_cast_members: false)
    expect(dates).to be_empty
  end

  it "never lists a course, whose cast is its students" do
    cast!
    show.finalize_casting!
    production.update_column(:production_type, "course")

    expect(dates).to be_empty
  end

  it "lists nothing for someone who turned coming dates off" do
    cast!
    show.finalize_casting!
    person.update!(coming_dates_visible: false)

    expect(dates).to be_empty
  end

  it "gives the time on the organization's own clock" do
    org.update!(time_zone: "Pacific Time (US & Canada)")
    show.update!(date_and_time: Time.utc(2027, 6, 5, 3, 0))
    cast!
    show.finalize_casting!

    starts = described_class.for(person, at: Time.utc(2027, 6, 1)).first.starts_at

    expect(starts.strftime("%b %-d %-l:%M %p")).to eq("Jun 4 8:00 PM")
  end

  describe "where the tickets are" do
    before do
      cast!
      show.finalize_casting!
    end

    it "is nothing when the date has no tickets anywhere" do
      expect(dates.first.ticket_link).to be_none
    end

    it "is the date's own ticket page while the box office is open" do
      TicketingProfile.for(org).update!(enabled: true, slug: "blueroom")
      listing = TicketListing.create!(show: show, status: "on_sale")
      listing.ticket_tiers.create!(name: "General", price_cents: 1_500, quantity: 40)

      link = dates.first.ticket_link

      expect(link).to be_cocoscout
      expect(link.state).to eq(:on_sale)
      expect(dates.first.listing).to eq(listing)
    end

    it "is nothing while the box office is closed, though the date has a listing" do
      TicketingProfile.for(org).update!(enabled: false, slug: "blueroom")
      TicketListing.create!(show: show, status: "on_sale")

      expect(dates.first.ticket_link).to be_none
    end

    it "is the production's link when tickets are sold somewhere else" do
      production.update!(tickets_mode: "elsewhere", tickets_url: "https://www.eventbrite.com/e/123")

      link = dates.first.ticket_link

      expect(link).to be_outside
      expect(link.url).to eq("https://www.eventbrite.com/e/123")
      expect(link.site).to eq("Eventbrite")
    end
  end
end
