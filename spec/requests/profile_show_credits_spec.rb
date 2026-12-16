# frozen_string_literal: true

require "rails_helper"

# Profile refresh, piece 6: the shows a performer was cast in on CocoScout
# are offered to them as credits, and a credit made from one is confirmed by
# the organization that cast them.
RSpec.describe "Credits for the shows a performer was in", type: :request do
  let(:user) { create(:user, password: "Password123!") }
  let!(:person) { create(:person, user: user, email: user.email_address, name: "Dana Morris", public_key: "danamorris") }
  let(:blue_room) { create(:organization, :pro, name: "Blue Room Theater") }
  let(:showcase) { create(:production, organization: blue_room, name: "The Friday Showcase") }
  let(:host) { create(:role, production: showcase, name: "Host") }
  let(:performer) { create(:role, production: showcase, name: "Performer") }

  # Casts the person on a date of the production.
  def cast(production, at, role: nil, who: person, **show_attributes)
    show = create(:show, production: production, date_and_time: at, **show_attributes)
    create(:show_person_role_assignment, show: show, assignable: who, role: role || create(:role, production: production, name: "Performer"))
    show
  end

  def sign_in = post(handle_signin_path, params: { email_address: user.email_address, password: "Password123!" })

  def page = Nokogiri::HTML(response.body)

  def shows = ProfileShowCredits.new(person.reload)

  def add(ticked:, listed:, **more)
    post show_credits_profile_path(person), as: :turbo_stream, params: { production_ids: ticked, listed: listed, **more }
  end

  def redrawn = Nokogiri::HTML.fragment(response.body).at_css("turbo-stream[target='performance-history'] template")

  def notice = Nokogiri::HTML.fragment(response.body).at_css("turbo-stream[target='notice-container'] template").text.squish

  before do
    travel_to Time.utc(2026, 12, 14, 18)
    cast(showcase, Time.utc(2024, 3, 1, 20), role: host)
    cast(showcase, Time.utc(2025, 6, 1, 20), role: host)
    cast(showcase, Time.utc(2026, 2, 1, 20), role: performer)
  end

  describe "which shows count" do
    it "reads the dates they played: the roles by how often, the years, and how many dates" do
      entry = shows.offered.sole

      expect(entry.title).to eq("The Friday Showcase")
      expect(entry.role_names).to eq(%w[Host Performer])
      expect(entry.role).to eq("Host and Performer")
      expect([ entry.first_year, entry.last_year, entry.dates ]).to eq([ 2024, 2026, 3 ])
      expect(entry.meta).to eq("Host and Performer · Blue Room Theater · 2024 to 2026 · 3 dates")
    end

    it "leaves out what nobody was cast in for an audience, or was not played" do
      later = create(:production, organization: blue_room, name: "Coming Soon")
      cast(later, 2.weeks.from_now)
      canceled = create(:production, organization: blue_room, name: "Called Off")
      cast(canceled, 1.month.ago, canceled: true)
      rehearsed = create(:production, organization: blue_room, name: "Only Rehearsed")
      cast(rehearsed, 1.month.ago, event_type: :rehearsal)
      course = create(:production, organization: blue_room, name: "Improv 101", production_type: "course")
      cast(course, 1.month.ago)
      somebody_elses = create(:production, organization: blue_room, name: "Not Mine")
      cast(somebody_elses, 1.month.ago, who: create(:person))

      expect(shows.entries.map(&:title)).to eq([ "The Friday Showcase" ])
    end

    it "never names an organization that hides its cast" do
      showcase.update!(show_cast_members: false)

      expect(shows.entries).to be_empty
    end
  end

  describe "in the editor" do
    before { sign_in }

    it "asks about the shows that are not in their credits, ticked" do
      get profile_section_path("credits")

      box = page.at_css("#performance-history [data-shows-you-were-in]")
      expect(box.at_css("h3").text).to eq("1 show you were in is not in your credits")
      expect(box.text.squish).to include("It arrives confirmed, because the organization cast you. If you skip it, we won't suggest it again.")
      row = box.at_css("[data-show-you-were-in='#{showcase.id}']")
      expect(row.text.squish).to eq("The Friday Showcase Host and Performer · Blue Room Theater · 2024 to 2026 · 3 dates")
      tick = row.at_css("input[type='checkbox']")
      expect([ tick["name"], tick["value"], tick["form"], tick["checked"] ]).to eq([ "production_ids[]", showcase.id.to_s, "shows-offered-form", "checked" ])
      expect(tick["class"]).to include("accent-pink-500")
      expect(box.css("button[type='submit'][form='shows-offered-form']").map { |button| [ button.text.squish, button["name"] ] }).to eq([ [ "Add to my credits", nil ], [ "Skip this one", "skip" ] ])
      # The tick-boxes' own form is not inside the Credits form.
      form = page.at_css("form#shows-offered-form")
      expect(form["action"]).to eq(show_credits_profile_path(person))
      expect(form.ancestors("form")).to be_empty
      expect(page.at_css("[data-shows-left-off]")).to be_nil
    end

    it "adds a ticked show as a credit the organization confirms" do
      add(ticked: [ showcase.id ], listed: [ showcase.id ])

      credit = person.performance_credits.reload.sole
      expect(credit).to have_attributes(production_id: showcase.id, title: "The Friday Showcase", location: "Blue Room Theater",
                                        role: "Host and Performer", year_start: 2024, year_end: 2026, ongoing: false, performance_section_id: nil)
      expect(notice).to eq("1 credit added")
      expect(redrawn.at_css("[data-shows-you-were-in]")).to be_nil
      row = redrawn.at_css("[data-credit-id='#{credit.id}']")
      expect(row.at_css("[data-confirmed]").text.squish).to eq("Confirmed by Blue Room Theater")
    end

    it "puts them in the section chosen" do
      improv = person.performance_sections.create!(name: "Improv")

      add(ticked: [ showcase.id ], listed: [ showcase.id ], section_choice: improv.id)

      expect(person.performance_credits.reload.sole.performance_section).to eq(improv)
    end

    it "confirms a credit they already typed in under that name, keeping their words" do
      improv = person.performance_sections.create!(name: "Improv")
      own = person.performance_credits.create!(title: "the friday showcase", role: "Host, 31 dates", year_start: 2023, performance_section: improv,
                                               notes: "Every Friday.", link_url: "https://blueroom.example/friday")

      add(ticked: [ showcase.id ], listed: [ showcase.id ])

      expect(person.performance_credits.reload.sole).to have_attributes(
        id: own.id, production_id: showcase.id, title: "The Friday Showcase", location: "Blue Room Theater", year_start: 2024, year_end: 2026,
        role: "Host, 31 dates", notes: "Every Friday.", link_url: "https://blueroom.example/friday", performance_section_id: improv.id
      )
    end

    it "leaves an unticked show off, and does not ask again" do
      late = create(:production, organization: blue_room, name: "Late Lineup")
      cast(late, Time.utc(2025, 9, 1, 20))

      add(ticked: [ late.id ], listed: [ showcase.id, late.id ])

      expect(person.performance_credits.reload.map(&:title)).to eq([ "Late Lineup" ])
      expect(person.reload.shows_left_off_credits).to eq([ showcase.id ])
      expect(redrawn.at_css("[data-shows-you-were-in]")).to be_nil
      left = redrawn.at_css("[data-shows-left-off]")
      expect(left.at_css("summary").text.squish).to eq("Shows you left off (1)")
      tick = left.at_css("[data-show-you-were-in='#{showcase.id}'] input[type='checkbox']")
      expect([ tick["form"], tick["checked"] ]).to eq([ "shows-left-off-form", nil ])

      # Ticked there later, it is a credit and no longer left off.
      add(ticked: [ showcase.id ], listed: [ showcase.id ])
      expect(person.performance_credits.reload.map(&:title)).to contain_exactly("Late Lineup", "The Friday Showcase")
      expect(person.reload.shows_left_off_credits).to be_empty
    end

    it "says so when everything was unticked" do
      add(ticked: [], listed: [ showcase.id ])

      expect(person.performance_credits.reload).to be_empty
      expect(notice).to eq("Skipped. It is in Credits, under “Shows you left off”.")
    end

    it "skips them all in one press, ticked or not, and only suggests a show played since" do
      late = create(:production, organization: blue_room, name: "Late Lineup")
      cast(late, Time.utc(2025, 9, 1, 20))
      get profile_path
      box = page.at_css("[data-shows-you-were-in]")
      expect(box.css("button").map { |button| button.text.squish }).to eq([ "Add to my credits", "Skip all of these" ])

      post show_credits_profile_path(person), params: { skip: "1", production_ids: [ showcase.id, late.id ], listed: [ showcase.id, late.id ], from: "overview" }

      expect(response).to redirect_to(profile_path)
      expect(person.performance_credits.reload).to be_empty
      follow_redirect!
      expect(page.at_css("[data-shows-you-were-in]")).to be_nil
      get profile_section_path("credits")
      expect(page.at_css("[data-shows-left-off] summary").text.squish).to eq("Shows you left off (2)")
      expect(page.css("[data-shows-left-off] button").map { |button| button.text.squish }).to eq([ "Add to my credits" ])

      cast(create(:production, organization: blue_room, name: "Brand New"), 1.day.ago)
      get profile_path
      expect(page.css("[data-show-you-were-in]").map { |row| row.at_css("span span").text.squish }).to eq([ "Brand New" ])
    end

    it "adds nothing for a show they were not in, or one that was not listed" do
      other = create(:production, organization: blue_room, name: "Not Mine")
      cast(other, 1.month.ago, who: create(:person))

      add(ticked: [ other.id, showcase.id ], listed: [ other.id ])

      expect(person.performance_credits.reload).to be_empty
    end

    it "does nothing for somebody else's profile" do
      stranger = create(:person)

      post show_credits_profile_path(stranger), params: { production_ids: [ showcase.id ], listed: [ showcase.id ] }

      expect(response).to redirect_to(profile_path)
      expect(PerformanceCredit.count).to eq(0)
    end

    context "with a confirmed credit" do
      let!(:credit) { shows.add!([ showcase.id ]).sole }

      it "offers only the role, the section, the link, and the note to change" do
        get profile_section_path("credits")

        row = page.at_css("[data-credit-id='#{credit.id}']")
        names = row.css("[data-row-panel] input:not([type='hidden']), [data-row-panel] select, [data-row-panel] textarea").map { |field| field["name"][/\[(\w+)\]\z/, 1] }
        expect(names).to eq(%w[role section_choice new_section_name link_url notes])
        expect(row.at_css("[data-confirmed-note]").text.squish).to eq(
          "The Friday Showcase, 2024 to 2026. Blue Room Theater confirmed this credit, so the show’s name, the organization, and the dates come from them. " \
          "The role wording, the section, the link, and the note are yours."
        )
        expect(row.at_css("[data-remove-message]")["data-remove-message"]).to include("You can add it again from “Shows you left off”")
      end

      it "keeps the organization's words whatever a form sends, and takes theirs" do
        patch update_profile_path(person), as: :turbo_stream, params: { person: { performance_credits_attributes: { "0" => {
          id: credit.id, title: "My Own Show", location: "Me", year_start: 1999, year_end: 2030, ongoing: "1", role: "Host of 31 Fridays", notes: "Sold out."
        } } } }

        expect(credit.reload).to have_attributes(title: "The Friday Showcase", location: "Blue Room Theater", year_start: 2024, year_end: 2026, ongoing: false,
                                                 role: "Host of 31 Fridays", notes: "Sold out.", production_id: showcase.id)
      end

      it "leaves its show off when the credit is removed" do
        patch update_profile_path(person), as: :turbo_stream, params: { person: { performance_credits_attributes: { "0" => { id: credit.id, _destroy: "1" } } } }

        expect(person.performance_credits.reload).to be_empty
        expect(person.reload.shows_left_off_credits).to eq([ showcase.id ])
        expect(redrawn.at_css("[data-shows-you-were-in]")).to be_nil
        expect(redrawn.at_css("[data-shows-left-off] summary").text.squish).to eq("Shows you left off (1)")
      end

      it "brings it up to date when the editor is opened" do
        showcase.update!(name: "The Friday Night Showcase")
        blue_room.update!(name: "The Blue Room")
        travel_to Time.utc(2027, 3, 1, 18)
        cast(showcase, Time.utc(2027, 1, 8, 20), role: host)
        sign_in

        get profile_section_path("credits")

        expect(credit.reload).to have_attributes(title: "The Friday Night Showcase", location: "The Blue Room", year_start: 2024, year_end: 2027, role: "Host and Performer")
      end

      it "goes back to being their own when the organization takes them off its dates" do
        ShowPersonRoleAssignment.where(assignable: person).destroy_all

        get profile_section_path("credits")

        expect(credit.reload).to have_attributes(production_id: nil, title: "The Friday Showcase", location: "Blue Room Theater", year_start: 2024)
        expect(page.at_css("[data-credit-id='#{credit.id}'] [data-confirmed]")).to be_nil
      end

      it "stays theirs when the production is deleted" do
        showcase.destroy!

        expect(credit.reload).to have_attributes(production_id: nil, title: "The Friday Showcase")
      end
    end
  end

  describe "on their page" do
    it "marks a confirmed credit, and says who they worked with" do
      shows.add!([ showcase.id ])
      person.performance_credits.create!(title: "Festival set", role: "Selected performer", year_start: 2023, location: "A festival")
      person.performance_credits.create!(title: "Open mic", role: "Comic", year_start: 2022)

      get "/danamorris"

      credits = page.at_css("section#credits")
      expect(credits.at_css("[data-confirmed-legend]").text.squish).to eq("Confirmed by the organization that produced it")
      rows = credits.css("tbody tr")
      confirmed = rows.find { |row| row.text.include?("The Friday Showcase") }
      expect(confirmed.css("td").map { |cell| cell.text.squish }).to eq([ "2024 to 2026", "The Friday Showcase", "Host and Performer", "Blue Room Theater" ])
      expect(confirmed.at_css("svg[data-confirmed]")["aria-label"]).to eq("Confirmed")
      expect(rows.find { |row| row.text.include?("Festival set") }.at_css("svg[data-confirmed]")).to be_nil
      expect(credits.at_css("[data-worked-with]").text.squish).to eq("Worked with Blue Room Theater on CocoScout.")
    end

    it "says nothing about confirming when no credit is confirmed" do
      person.performance_credits.create!(title: "Festival set", year_start: 2023)

      get "/danamorris"

      expect(page.at_css("[data-confirmed-legend]")).to be_nil
      expect(page.at_css("[data-worked-with]")).to be_nil
    end
  end
end
