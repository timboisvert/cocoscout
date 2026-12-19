# frozen_string_literal: true

require "rails_helper"

# The casting board: press a spot, choose from the list beside it, read about
# someone in their card, and cast, move, or take out. Nothing is dragged.
RSpec.describe "The casting board", type: :request do
  let(:password) { "Password123!" }
  let(:owner) { create(:user, password: password) }
  let!(:org) { create(:organization, :pro, owner: owner) }
  let!(:owner_role) { create(:organization_role, :manager, user: owner, organization: org) }
  let(:production) { create(:production, organization: org, casting_mode: "act_based") }
  let!(:magic)   { create(:role, production: production, name: "Magic", position: 0) }
  let!(:variety) { create(:role, production: production, name: "Variety", position: 1) }
  let(:show) { create(:show, production: production, date_and_time: 2.weeks.from_now) }
  let(:ada) { create(:person, name: "Ada Lark").tap { |p| org.people << p } }
  let(:bo)  { create(:person, name: "Bo Finch").tap { |p| org.people << p } }

  before do
    [ ada, bo ].each { |person| create(:talent_pool_membership, talent_pool: production.talent_pool, member: person) }
    post handle_signin_path, params: { email_address: owner.email_address, password: password }
  end

  def page = Nokogiri::HTML(response.body)
  def act(name) = show.custom_roles.find_by!(name: name)
  def cast!(person, name) = create(:show_person_role_assignment, show: show, role: act(name), assignable: person)
  def who = show.show_person_role_assignments.reload.map { |one| [ one.role.name, one.assignable&.name || one.guest_name ] }.sort

  it "opens with nothing chosen, and a button to start with the first empty spot" do
    get manage_casting_show_cast_path(production, show)

    expect(response).to have_http_status(:ok)
    expect(page.css("[data-spot]").map { |spot| spot["data-label"] }).to eq([ "Act 1 · Magic", "Act 2 · Variety" ])
    expect(page.at_css("[data-spot][data-chosen]")).to be_nil
    expect(page.text).to include("Choose a spot to cast")
    expect(response.body).not_to include("drop-role", "drag-cast-member")
  end

  describe "the people to choose from" do
    it "shows only available people once someone is, everyone when that is switched off, and keeps each row to the name and the answer" do
      create(:show_availability, :available, show: show, available_entity: bo)
      get manage_casting_show_choose_path(production, show, role_id: act("Magic").id)

      expect(page.css("[data-choice] button").map(&:text)).to eq([ "Bo Finch" ])
      expect(page.at_css("input[type=checkbox][name=available]")["checked"]).to be_present

      get manage_casting_show_choose_path(production, show, role_id: act("Magic").id, available: "0")
      rows = page.css("[data-choice]")
      expect(rows.map { |row| row.at_css("button").text }).to eq([ "Bo Finch", "Ada Lark" ])
      expect(page.at_css("input[type=checkbox][name=available]")["checked"]).to be_nil
      expect(rows.first.text.squish).to eq("BF Bo Finch Available")
      expect(rows.first.css("button").size).to eq(1)
      expect(page.text).not_to include("Last cast", "this year")
    end

    it "searches by name, and looks at everyone in Contacts when asked" do
      cy = create(:person, name: "Cy Wren").tap { |p| org.people << p }
      get manage_casting_show_choose_path(production, show, role_id: act("Magic").id, only: "people", q: "wren")
      expect(page.css("[data-choice]")).to be_empty

      get manage_casting_show_choose_path(production, show, role_id: act("Magic").id, only: "people", q: "wren", from: "contacts")
      expect(page.css("[data-choice]").map { |row| row["data-person-id"] }).to eq([ cy.id.to_s ])
    end
    # Ronnie, 2026-12-19: after casting someone, the next spot opened on the
    # first choices again, so the filters were set again for every spot.
    it "opens the next spot on the last “Choose from” and “What they do”, for this person and this production" do
      cy = create(:person, name: "Cy Wren").tap { |p| org.people << p }
      burlesque = org.casting_labels.create!(kind: CastingLabel::DOES, name: "Burlesque")
      CastingLabels.new(org).set!(cy, does: [ "Burlesque" ])

      get manage_casting_show_choose_path(production, show, role_id: act("Magic").id)
      expect(page.at_css("select[name=from] option[selected]")["value"]).to eq("pools")

      get manage_casting_show_choose_path(production, show, role_id: act("Magic").id, only: "people", from: "contacts", does: burlesque.id, available: "0")
      expect(page.css("[data-choice]").map { |row| row["data-person-id"] }).to eq([ cy.id.to_s ])

      get manage_casting_show_choose_path(production, show, role_id: act("Variety").id)
      expect(page.at_css("select[name=from] option[selected]")["value"]).to eq("contacts")
      expect(page.at_css("select[name=does] option[selected]")["value"]).to eq(burlesque.id.to_s)
      expect(page.at_css("input[type=checkbox][name=available]")["checked"]).to be_nil # switched off by hand, for this date
      expect(owner.reload.page_choices["casting_#{production.id}"]).to eq("from" => "contacts", "does" => burlesque.id.to_s, "show" => show.id, "available" => "0")

      # Another date of the production opens on what its own people answered.
      later = create(:show, production: production, date_and_time: 3.weeks.from_now)
      create(:show_availability, :available, show: later, available_entity: cy)
      get manage_casting_show_choose_path(production, later, role_id: later.custom_roles.find_by!(name: "Magic").id)
      expect(page.at_css("input[type=checkbox][name=available]")["checked"]).to be_present
      expect(page.at_css("select[name=from] option[selected]")["value"]).to eq("contacts")

      # Another production opens on its own first choices.
      other = create(:production, organization: org, casting_mode: "act_based")
      create(:role, production: other, name: "Song", position: 0)
      date = create(:show, production: other, date_and_time: 3.weeks.from_now)
      get manage_casting_show_choose_path(other, date, role_id: date.custom_roles.first.id)
      expect(page.at_css("select[name=does] option[selected]")["value"]).to eq("")
    end
  end

  describe "one person's card" do
    it "has how they have done on one line of time, what they do, and ends with casting them or “Not this person”" do
      past = create(:show, production: production, date_and_time: 3.weeks.ago)
      create(:show_person_role_assignment, show: past, role: past.custom_roles.find_by!(name: "Magic"), assignable: ada)
      RoleVacancy.create!(show: past, role: past.custom_roles.find_by!(name: "Magic"), vacated_by: ada, vacated_at: 4.weeks.ago, status: "filled", filled_by: bo, created_at: 4.weeks.ago)

      get manage_casting_show_person_path(production, show, ada, role_id: act("Magic").id)

      expect(response).to have_http_status(:ok)
      words = page.text.squish
      expect(words).to include("Recent performances", "What they do Add Nothing is chosen yet.")
      expect(words).not_to include("Needed a replacement 1 time")
      tips = page.css("svg circle[data-tip]").map { |dot| dot["data-tip"] }
      expect(tips).to eq([ "#{past.date_and_time.strftime('%A, %B %-d')} · #{production.name} · Magic. Needed a replacement. Bo Finch replaced them." ])
      expect(page.at_css("#recent-dates").key?("hidden")).to be(true)
      expect(page.at_css("#recent-dates li").text.squish).to include(production.name, "Magic", "Needed a replacement. Bo Finch replaced them.")
      # Every date is this production's, so there is nothing for "Only" to hide
      expect(words).not_to include("Only #{production.name}", "in the past year")
      expect(page.at_css("h2 a")["href"]).to eq(manage_person_path(ada))
      expect(page.text).not_to include("Open in Contacts")
      expect(page.css("button").map { |button| button.text.squish }).to include("Not this person", "Cast as Act 1 · Magic")
    end

    it "shows what they do and what they are good for, set from the card without leaving the board" do
      CastingLabel::KINDS.each { |kind| CastingLabel.start_list!(org, kind) }
      patch manage_casting_labels_person_path(ada), params: { does: %w[Magic Improv], good_for: [ "Family shows" ] }, headers: { "X-Requested-With" => "XMLHttpRequest" }
      expect(response).to have_http_status(:no_content)

      get manage_casting_show_person_path(production, show, ada, role_id: act("Magic").id)
      expect(page.text.squish).to include("What they do Change Improv Magic Good for Family shows")
    end

    it "offers “Only” this production once they have dates in another, and marks those" do
      other = create(:production, organization: org, name: "A Very Long Name For A Production Indeed")
      there = create(:role, production: other, name: "Host")
      create(:show_person_role_assignment, show: create(:show, production: other, date_and_time: 2.weeks.ago), role: there, assignable: ada)
      create(:show_person_role_assignment, show: create(:show, production: production, date_and_time: 1.week.ago).tap { |date| @role = date.custom_roles.first }, role: @role, assignable: ada)
      create(:show_person_role_assignment, show: create(:show, production: production, date_and_time: 8.months.ago).tap { |date| @old = date.custom_roles.first }, role: @old, assignable: ada)

      get manage_casting_show_person_path(production, show, ada, role_id: act("Magic").id)

      expect(page.at_css("[data-recent] label").text.squish).to eq("Only #{production.name.truncate(24)}")
      expect(page.css("svg circle[data-tip]").map { |dot| dot["data-other"].present? }).to eq([ true, false ])
      expect(page.css("#recent-dates li").map { |row| row.key?("data-other") }).to eq([ false, true ])
    end

    it "says so for someone never cast" do
      get manage_casting_show_person_path(production, show, bo, role_id: act("Magic").id)
      expect(page.text.squish).to include("You have not cast Bo before.")
    end

    it "keeps the team's note about them" do
      patch manage_casting_show_person_note_path(production, show, ada), params: { body: "Great with families." }
      expect(CastingNote.find_by!(organization: org, person: ada)).to have_attributes(body: "Great with families.", updated_by: owner)

      get manage_casting_show_person_path(production, show, ada, role_id: act("Magic").id)
      expect(page.text).to include("Great with families.")

      patch manage_casting_show_person_note_path(production, show, ada), params: { body: " " }
      expect(CastingNote.where(person: ada)).to be_empty
    end

    it "is not for someone from another organization" do
      get manage_casting_show_person_path(production, show, create(:person), role_id: act("Magic").id)
      expect(response).to have_http_status(:not_found)
    end
  end

  describe "casting" do
    it "casts someone and draws the board again" do
      post manage_casting_show_assign_person_path(production, show), params: { role_id: act("Magic").id, person_id: ada.id }

      expect(response).to have_http_status(:ok)
      expect(who).to eq([ [ "Magic", "Ada Lark" ] ])
      body = response.parsed_body
      expect(body.keys).to include("bar_html", "roles_html", "foot_html", "notify_modal_html")
      expect(body["bar_html"]).to include("1 of 2 cast")
      # Notify is the task at the top of the right column, not a button in the bar
      expect(body["bar_html"]).not_to include("Notify 1 person")
      expect(body["task_html"]).to include("1 person has not been notified", "Notify 1 person")
      expect(Nokogiri::HTML(body["roles_html"]).at_css("[data-spot]")["data-name"]).to eq("Ada Lark")
    end

    it "puts someone else in a spot that is taken, and a guest in one" do
      taken = cast!(ada, "Magic")
      post manage_casting_show_replace_assignment_path(production, show), params: { assignment_id: taken.id, new_person_id: bo.id }
      expect(who).to eq([ [ "Magic", "Bo Finch" ] ])

      post manage_casting_show_assign_guest_path(production, show), params: { role_id: act("Variety").id, guest_name: "Gigi Guest" }
      expect(who).to eq([ [ "Magic", "Bo Finch" ], [ "Variety", "Gigi Guest" ] ])
    end

    it "moves someone to an open act, and trades two people" do
      mine = cast!(ada, "Magic")
      post manage_casting_show_move_assignment_path(production, show), params: { assignment_id: mine.id, role_id: act("Variety").id }
      expect(response).to have_http_status(:ok)
      expect(who).to eq([ [ "Variety", "Ada Lark" ] ])

      cast!(bo, "Magic")
      post manage_casting_show_move_assignment_path(production, show), params: { assignment_id: show.show_person_role_assignments.find_by!(assignable: ada).id, role_id: act("Magic").id }
      expect(who).to eq([ [ "Magic", "Ada Lark" ], [ "Variety", "Bo Finch" ] ])
    end

    it "takes someone out" do
      mine = cast!(ada, "Magic")
      post manage_casting_show_remove_person_path(production, show), params: { assignment_id: mine.id }
      expect(who).to be_empty
    end
  end
end
