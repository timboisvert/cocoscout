# frozen_string_literal: true

require "rails_helper"

# A person can belong to several organizations. The History tile and window
# on a contact's page are one organization's view of that person, so the feed
# lists only what happened at the organization reading it: nothing from
# another organization, and never another organization's name.
RSpec.describe PersonHistoryFeed, "one organization's view" do
  let(:home) { create(:organization, owner: create(:user), name: "Home Playhouse") }
  let(:away) { create(:organization, owner: create(:user), name: "Away Theater Company") }
  let(:person) { create(:person, name: "Dana Morris") }
  let(:coworker) { create(:person, name: "Priya Kaur") }

  # One entry of every kind the feed lists (two sign-ups: one in a slot and
  # one still queued with no slot), all at `organization`, each at its own
  # time counting back from `newest`.
  def activity_at(organization, label, newest:)
    clock = newest
    tick = -> { clock -= 1.hour }

    production = create(:production, organization: organization, name: "#{label} Revue")
    location = create(:location, organization: organization, name: "#{label} Stage")
    show = create(:show, production: production, location: location, secondary_name: "#{label} Gala",
                         date_and_time: 2.weeks.from_now, casting_finalized_at: tick.call)
    role = create(:role, production: production, name: "#{label} Lead")

    cycle = create(:audition_cycle, production: production)
    session = create(:audition_session, audition_cycle: cycle, location: location, start_at: tick.call, end_at: clock + 30.minutes)
    request = create(:audition_request, audition_cycle: cycle, requestable: person, created_at: tick.call)
    create(:audition, auditionable: person, audition_request: request, audition_session: session, accepted_at: tick.call)
    AuditionSessionAvailability.create!(available_entity: person, audition_session: session, status: :available, updated_at: tick.call)

    form = create(:sign_up_form, production: production, name: "#{label} Open Mic")
    create(:sign_up_registration, person: person, sign_up_slot: create(:sign_up_slot, sign_up_form: form), registered_at: tick.call)
    create(:sign_up_registration, :queued, person: person,
           sign_up_form_instance: create(:sign_up_form_instance, sign_up_form: form, show: show), registered_at: tick.call)

    create(:course_registration, person: person, registered_at: tick.call,
           course_offering: create(:course_offering, production: production, title: "#{label} Improv 101"))

    create(:role_vacancy, show: show, role: role, vacated_by: person, vacated_at: tick.call)
    create(:role_vacancy, :filled, show: show, role: role, filled_by: person, filled_at: tick.call)

    shift = create(:shift, organization: organization, house_role: create(:house_role, organization: organization, name: "#{label} Bar"))
    create(:shift_vacancy, shift: shift, vacated_by: person, vacated_at: tick.call)
    create(:shift_vacancy, shift: shift, vacated_by: coworker, vacated_at: clock - 1.day,
                           filled_by: person, filled_at: tick.call, status: "filled")

    create(:show_person_role_assignment, show: show, role: role, assignable: person)
  end

  let(:every_kind) do
    {
      audition_request: 1, audition: 1, audition_accepted: 1, audition_session_availability: 1,
      sign_up: 2, course: 1, vacancy_created: 2, vacancy_filled: 2, cast: 1
    }
  end

  def words(entries)
    entries.flat_map { |entry| [ entry.title, entry.subtitle, entry.details ] }.compact.join(" | ")
  end

  before do
    activity_at(home, "Home", newest: 1.day.ago)
    activity_at(away, "Away", newest: 1.hour.ago)
  end

  it "lists what the person did at the organization reading it, and nothing from another" do
    entries = described_class.new(person, organization: home).page(limit: 50)

    expect(entries.map(&:kind).tally).to eq(every_kind)
    expect(words(entries)).to include("Home Revue", "Home Playhouse", "Home Improv 101", "Home Open Mic")
    expect(words(entries)).not_to include("Away")
  end

  it "gives the other organization its own entries only" do
    entries = described_class.new(person, organization: away).page(limit: 50)

    expect(entries.map(&:kind).tally).to eq(every_kind)
    expect(words(entries)).to include("Away Revue", "Away Theater Company")
    expect(words(entries)).not_to include("Home")
  end

  it "takes the most recent entry from the organization reading it, though another's is newer" do
    newest = described_class.new(person, organization: home).most_recent

    expect(newest.occurred_at).to be < 23.hours.ago
    expect(words([ newest ])).to include("Home")
  end

  it "pages through one organization's entries, each once, newest first" do
    feed = described_class.new(person, organization: home)
    seen = []
    before = nil

    loop do
      entries = feed.page(limit: 5, before: before)
      break if entries.empty?

      seen.concat(entries)
      before = entries.last.occurred_at
    end

    expect(seen.size).to eq(every_kind.values.sum)
    expect(seen.map(&:occurred_at)).to eq(seen.map(&:occurred_at).sort.reverse)
    expect(words(seen)).not_to include("Away")
  end

  it "lists nothing for an organization the person has done nothing at" do
    elsewhere = create(:organization, owner: create(:user), name: "Third Stage")

    expect(described_class.new(person, organization: elsewhere).page(limit: 50)).to eq([])
    expect(described_class.new(person, organization: elsewhere).most_recent).to be_nil
  end

  it "lists nothing when no organization is reading" do
    expect(described_class.new(person, organization: nil).page(limit: 50)).to eq([])
  end
end
