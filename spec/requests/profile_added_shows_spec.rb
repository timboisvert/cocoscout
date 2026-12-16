# frozen_string_literal: true

require "rails_helper"

# A performer adds a show they are in that nobody cast them in on CocoScout
# (Tim, 2026-12-16): at a shared venue, on their own public profile and post
# right away, and one record however many performers are in it.
RSpec.describe "Shows a performer adds", type: :request do
  let(:password) { "Password123!" }
  let(:user) { create(:user, password: password) }
  let!(:dana) { create(:person, name: "Dana Morris", user: user, email: user.email_address).tap { |person| user.update!(default_person: person) } }
  let(:venue) { Venue.create!(name: "The Annoyance Theatre", address1: "851 W Belmont Ave", city: "Chicago", state: "IL", postal_code: "60657") }
  let(:day) { 10.days.from_now.in_time_zone("America/Chicago").to_date }
  let(:given) { { name: "Late Lineup", venue_id: venue.id, date: day.iso8601, time: "20:00", tickets_url: "eventbrite.com/e/1" } }

  before { post handle_signin_path, params: { email_address: user.email_address, password: password } }

  def answer = response.parsed_body
  def add(**changes) = post(add_profile_show_path, params: given.merge(changes))
  def entries(person = dana) = ProfileComingDates.new(person, whatever_their_switch: true, hidden_too: true).entries

  it "adds it on the venue's clock, and lists it on My Profile and the public profile" do
    add
    expect(answer["path"]).to eq("/profile/shows")
    show = OutsideShow.sole
    expect(show).to have_attributes(name: "Late Lineup", venue: venue, tickets_url: "https://eventbrite.com/e/1", added_by_person: dana, room_name: nil)
    expect(show.starts_at).to eq(ActiveSupport::TimeZone["America/Chicago"].local(day.year, day.month, day.day, 20))

    get "/profile/shows"
    expect(response.body).to include("Late Lineup", "The Annoyance Theatre, Chicago", "Add a show", "Remove this show?")
    get "/#{dana.public_key}"
    expect(response.body).to include("Late Lineup", "Tickets on Eventbrite")
    post_dates = ProfilePost.new(dana, month: day.strftime("%Y-%m")).data[:dates]
    expect(post_dates.sole).to include(title: "Late Lineup", venue: "The Annoyance Theatre", time: "8 PM", from: "You added it")
  end

  it "says what is missing, and refuses a date that has passed or a link that isn't one" do
    add(name: "", venue_id: "", date: "", time: "")
    expect(answer["errors"]).to eq("venue" => "Choose the venue.", "date" => "Enter the date.", "time" => "Enter the time.", "name" => "Enter the name of the show.")
    add(date: 2.days.ago.to_date.iso8601)
    expect(answer["errors"]).to eq("date" => "Enter a date that hasn't passed.")
    add(tickets_url: "javascript:alert(1)")
    expect(answer["errors"]["tickets_url"]).to include("whole web address")
    expect(OutsideShow.count).to eq(0)
  end

  it "asks when another performer added one like it, and puts both in the same show" do
    other = create(:person, name: "Marcus Bell")
    theirs = OutsideShow.create!(name: "The Late Lineup", venue: venue, starts_at: ActiveSupport::TimeZone["America/Chicago"].local(day.year, day.month, day.day, 20, 30), added_by_person: other)
    theirs.outside_show_people.create!(person: other)

    add
    expect(answer["words"]).to eq("A show at The Annoyance Theatre on that night is already here.")
    expect(answer["asks"].sole).to eq("value" => "outside-#{theirs.id}", "line" => "The Late Lineup · #{day.strftime('%A, %B %-d')}, 8:30 PM")
    expect(dana.outside_shows).to be_empty

    add(same: "outside-#{theirs.id}")
    expect(dana.outside_shows).to eq([ theirs ])
    # Nobody else's words are theirs to change now.
    patch added_profile_show_path(theirs), params: given.merge(name: "Mine")
    expect(response).to have_http_status(:not_found)

    add(same: "different", name: "Early Lineup")
    expect(OutsideShow.count).to eq(2)
  end

  context "when an organization's own date is there" do
    let(:organization) { create(:organization, :pro, time_zone: "Central Time (US & Canada)") }
    let(:production) { create(:production, organization: organization, name: "Starlight Revue") }
    let!(:date) { create(:show, production: production, location: organization.locations.create!(venue: venue), date_and_time: ActiveSupport::TimeZone["America/Chicago"].local(day.year, day.month, day.day, 20)) }

    it "offers it, then reads its name, time, and cancellation from it" do
      add
      expect(answer["asks"].sole["line"]).to include("Starlight Revue")
      add(same: "show-#{date.id}")
      expect(entries.sole.name).to eq("Starlight Revue")

      date.update!(date_and_time: date.date_and_time + 1.hour)
      expect(entries.sole.starts_at.hour).to eq(21)
      date.update!(canceled: true)
      expect(entries).to be_empty
    end

    it "never offers a date the organization keeps off its public page" do
      date.update!(public_profile_visible: false)
      add
      expect(answer["path"]).to be_present
    end

    it "lists it once when they are cast in it too" do
      add(same: "show-#{date.id}")
      role = create(:role, production: production)
      create(:show_person_role_assignment, show: date, role: role, assignable: dana)
      date.update!(casting_finalized_at: Time.current)
      expect(entries.map(&:added?)).to eq([ false ])
      dana.outside_show_people.delete_all
      add(same: "show-#{date.id}")
      expect(answer["errors"]["base"]).to eq("This show is already in your list.")
    end
  end

  it "adds a show at a new place, and someone's home is offered to nobody and shows no street" do
    place = { name: "Marcus's apartment", address1: "9 Harbor St", city: "Chicago", state: "IL", postal_code: "60614", private_home: "1" }
    add(venue_id: "", place: place)
    home = OutsideShow.sole.venue
    expect(home).to be_private_home
    get search_venues_path(q: "marcus")
    expect(answer["venues"]).to eq([])
    get "/#{dana.public_key}"
    expect(response.body).to include("apartment, Chicago")
    expect(response.body).not_to include("9 Harbor St")

    # Their own words change, and the home goes with the show.
    patch added_profile_show_path(OutsideShow.sole), params: given.merge(venue_id: home.id, name: "Living Room Lineup")
    expect(OutsideShow.sole.name).to eq("Living Room Lineup")
    delete added_profile_show_path(OutsideShow.sole)
    expect(OutsideShow.count).to eq(0)
    expect(Venue.where(id: home.id)).to be_empty
  end

  it "hides one, changes one, and refuses the same one twice" do
    add
    show = OutsideShow.sole
    patch update_added_profile_show_visibility_path(show), params: { value: "0" }
    get "/#{dana.public_key}"
    expect(response.body).not_to include("Late Lineup")
    expect(entries.sole.hidden).to be(true)

    add
    add(same: "different")
    expect(answer["errors"]["base"]).to eq("This show is already in your list.")

    # Spelled as the venue's own list has it, and renamed with it.
    room = venue.venue_rooms.create!(name: "Mainstage")
    patch added_profile_show_path(show), params: given.merge(time: "21:30", room_name: "mainstage ")
    expect(show.reload.place).to eq("The Annoyance Theatre, Chicago · Mainstage")
    other = venue.venue_rooms.create!(name: "Main Stage")
    VenueRoomMerge.new(room, into: other).call
    expect(show.reload.room_name).to eq("Main Stage")
    other.update!(name: "The Main Stage")
    expect(show.reload.room_name).to eq("The Main Stage")
    expect(show.local_time.hour).to eq(21)
  end

  it "is only ever about their own list" do
    other = create(:person)
    theirs = OutsideShow.create!(name: "Late Lineup", venue: venue, starts_at: 5.days.from_now, added_by_person: other)
    theirs.outside_show_people.create!(person: other)
    delete added_profile_show_path(theirs)
    expect(response).to have_http_status(:not_found)
    patch added_profile_show_path(theirs), params: given
    expect(response).to have_http_status(:not_found)
    expect(theirs.reload.name).to eq("Late Lineup")
  end
end
