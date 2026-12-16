# frozen_string_literal: true

require "rails_helper"

# A venue's accessibility answers show for every organization there until it
# answers itself (Tim, 2026-12-16: "Yes, share them"): VenueAccessAnswers.
RSpec.describe "A venue's accessibility, shared", type: :request do
  let(:password) { "Password123!" }
  let(:owner) { create(:user, password: password) }
  let(:org) { create(:organization, :pro, name: "Stars & Garters", owner: owner) }
  let!(:role) { create(:organization_role, :manager, user: owner, organization: org) }
  let(:other_org) { create(:organization, name: "Fig and the Foxes") }
  let(:theirs) { create(:location, organization: other_org, name: "The Lodge") }
  let(:ours) { create(:location, organization: org, name: "The Lodge", venue: theirs.venue) }
  let(:profile) { AccessProfile.for(Location.find(ours.id).default_room) }

  def answers!(owner, **given)
    given.each { |key, (answer, note)| owner.access_answers.create!(feature_key: key.to_s, answer: answer, note: note) }
  end

  it "shows another organization's Yes, No, and notes, and never its Ask us, who to ask, or words" do
    theirs.update!(access_email: "fig@example.com", access_guide_intro: "Fig's own welcome")
    answers!(theirs, step_free_entry: [ "yes", "On Lake Street" ], lift: [ "no", "One floor" ], quiet_room: [ "ask" ])

    expect(profile.answer("step_free_entry")).to eq("yes")
    expect(profile.note("step_free_entry")).to eq("On Lake Street")
    expect(profile.answer("lift")).to eq("no")
    expect(profile.answer("quiet_room")).to be_nil
    expect(profile).to have_attributes(contact_email: nil, guide_intro: nil, described_by: "other organizations at this venue")
  end

  it "uses the organization's own answer, the location's included, before anyone else's" do
    answers!(theirs, step_free_entry: [ "yes" ], lift: [ "yes" ])
    answers!(ours, step_free_entry: [ "no", "Two steps" ])

    expect(profile.answer("step_free_entry")).to eq("no")
    expect(profile.answer("lift")).to eq("yes")
    expect(profile.described_by).to eq("Stars & Garters and other organizations at this venue")
  end

  it "leaves out an answer two organizations disagree on" do
    third = create(:location, organization: create(:organization), name: "The Lodge", venue: theirs.venue)
    answers!(theirs, step_free_entry: [ "yes" ], lift: [ "yes" ])
    answers!(third, step_free_entry: [ "no" ], lift: [ "yes" ])

    expect(profile.answer("step_free_entry")).to be_nil
    expect(profile.answer("lift")).to eq("yes")
  end

  it "shares nothing at someone's home, another venue, or a location no longer used" do
    answers!(theirs, step_free_entry: [ "yes" ])
    expect(AccessProfile.for(create(:location, organization: org, name: "Elsewhere", address1: "9 Other St")).answered?).to be(false)

    theirs.update!(archived_at: Time.current)
    expect(profile.answered?).to be(false)
    theirs.update!(archived_at: nil)
    ours.venue.update_columns(private_home: true)
    expect(AccessProfile.for(Location.find(ours.id)).answered?).to be(false)
  end

  it "uses what was said about the same room, and not about another room" do
    [ theirs, ours ].each { |location| location.default_room.update_columns(name: "Mainstage") }
    shared = VenueRoom.create!(venue: theirs.venue, name: "Cabaret")
    their_cabaret = theirs.location_spaces.create!(name: "Cabaret")
    our_cabaret = ours.location_spaces.create!(name: "Cabaret")
    [ their_cabaret, our_cabaret ].each { |room| room.update_columns(venue_room_id: shared.id) }
    answers!(theirs, step_free_entry: [ "yes" ])
    answers!(their_cabaret, step_free_entry: [ "no", "Up a flight" ])

    expect(AccessProfile.for(our_cabaret.reload).answer("step_free_entry")).to eq("no")
    expect(AccessProfile.for(ours.reload.default_room).answer("step_free_entry")).to eq("yes")
  end

  it "says whose answers they are to the manager, and to a guest on the guide" do
    answers!(theirs, step_free_entry: [ "yes", "On Lake Street" ])
    post handle_signin_path, params: { email_address: owner.email_address, password: password }
    get manage_path

    get manage_location_path(ours)
    expect(response.body).to include("This comes from other organizations at this venue.")
    get manage_location_access_path(ours)
    page = Nokogiri::HTML(response.body)
    expect(page.at_css("#access-row-step_free_entry").text.squish).to include("From other organizations at this venue: Yes · On Lake Street")
    expect(page.css("#access-row-step_free_entry input[checked]")).to be_empty
    expect(page.text).to include("Other organizations at this venue show your Yes and No answers")
    expect(response.body).not_to include("Fig and the Foxes")

    patch manage_location_access_path(ours), params: { feature: "step_free_entry", answer: "no" }, as: :turbo_stream
    expect(response.body).not_to include("From other organizations at this venue: Yes")
    expect(theirs.access_answers.sole.answer).to eq("yes")
    patch manage_location_access_path(ours), params: { feature: "step_free_entry", mode: "clear" }, as: :turbo_stream
    expect(response.body).to include("From other organizations at this venue: Yes")

    TicketingProfile.for(org).update!(enabled: true, slug: "starsandgarters")
    get tickets_access_guide_path(org: "starsandgarters", room: ours.default_room.id)
    expect(response.body).to include("Step-free route from the street", "Described by other organizations at this venue")
  end
end
