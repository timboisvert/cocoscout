# frozen_string_literal: true

require "rails_helper"

# Casting an act-based show: the board renders the running order (numbered
# acts, intermission as a divider), a person can hold two acts, progress
# counts castable slots only, and the notification copy says "act".
RSpec.describe "Manage::Casting act-based board", type: :request do
  let(:password) { "Password123!" }
  let(:owner) { create(:user, password: password) }
  let!(:org) { create(:organization, owner: owner) }
  let!(:owner_role) { create(:organization_role, :manager, user: owner, organization: org) }
  let(:production) { create(:production, organization: org, casting_mode: "act_based") }
  let(:show) { create(:show, production: production) }

  # Lineup: Magic, Variety, — Intermission —, Magic (numbers 1, 2, 3; the break is unnumbered)
  let!(:magic_one) { create(:role, production: production, name: "Magic", position: 0) }
  let!(:variety)   { create(:role, production: production, name: "Variety", position: 1) }
  let!(:intermission) { create(:role, production: production, name: "Intermission", category: "break", position: 2) }
  let!(:magic_two) { create(:role, production: production, name: "Magic", position: 3) }

  let(:performer_user) { create(:user, password: password) }
  let!(:performer) { create(:person, user: performer_user).tap { |p| org.people << p } }

  before { post handle_signin_path, params: { email_address: owner.email_address, password: password } }

  describe "GET show cast" do
    it "renders the lineup with numbering that skips the break, and the break as a divider" do
      get manage_casting_show_cast_path(production, show)
      expect(response).to have_http_status(:ok)

      expect(response.body).to include("Running Order")
      # data-role-name carries the display label the JS uses in modals/toasts
      expect(response.body).to include('data-role-name="Act 1 · Magic"')
      expect(response.body).to include('data-role-name="Act 2 · Variety"')
      expect(response.body).to include('data-role-name="Act 3 · Magic"')
      expect(response.body).not_to include('data-role-name="Act 4')

      # The break is a divider, never a drop target
      expect(response.body).to include('data-role-break="true"')
      expect(response.body).not_to include(%(data-role-name="Intermission"))

      # Act-mode copy
      expect(response.body).to include("Cast this act")
      expect(response.body).to include("Casting settings")
      expect(response.body).to include("0 of 3 acts have been cast")
      expect(response.body).to include('data-drop-role-unit-value="act"')
    end
  end

  describe "the talent pool on an act-based board" do
    it "keeps a cast member full-strength and says what they're already doing" do
      create(:talent_pool_membership, talent_pool: production.talent_pool, member: performer)
      magic_copies = show.custom_roles.where(name: "Magic").order(:position)
      create(:show_person_role_assignment, show: show, role: magic_copies.first, assignable: performer)

      get manage_casting_show_cast_path(production, show)
      expect(response).to have_http_status(:ok)
      expect(response.body).to include("In this show: Magic (Act 1)")
    end

    # V1.1 plan §4, Move to…: on a phone someone's chip offers Move, which
    # lists the other acts in a sheet; desktop keeps the drag.
    it "offers Move to another act on a phone" do
      create(:talent_pool_membership, talent_pool: production.talent_pool, member: performer)
      magic_copies = show.custom_roles.where(name: "Magic").order(:position)
      assignment = create(:show_person_role_assignment, show: show, role: magic_copies.first, assignable: performer)

      get manage_casting_show_cast_path(production, show)
      doc = Nokogiri::HTML(response.body)
      move = doc.at_css("button[data-move-act]")
      expect(move["data-action"]).to eq("click->drop-role#openMoveSheet")
      expect(move["data-assignment-id"]).to eq(assignment.id.to_s)
      expect(move["data-assignable-id"]).to eq(performer.id.to_s)
      expect(move["data-role-name"]).to eq("Act 1 · Magic")
      expect(move.parent["class"]).to include("md:hidden")
      sheet = doc.at_css("#move-act-sheet")
      expect(sheet.at_css("[data-move-act-sheet]")["data-drop-role-target"]).to eq("moveList")
    end

    it "keeps them pickable in the phone's picker, and pins the count and Notify to the bottom (V1.1 plan §4, §6)" do
      create(:talent_pool_membership, talent_pool: production.talent_pool, member: performer)
      magic_copies = show.custom_roles.where(name: "Magic").order(:position)
      create(:show_person_role_assignment, show: show, role: magic_copies.first, assignable: performer)

      get manage_casting_show_cast_path(production, show)
      doc = Nokogiri::HTML(response.body)
      # The phone assigns through the shared People Picker, listing the pool
      # first; on an act-based night someone in the show stays pickable.
      picker = doc.at_css("[data-people-picker='cast-picker']")
      params = JSON.parse(picker["data-people-picker-params-value"])
      expect(params).to include("list" => "pool", "show_id" => show.id, "in_show" => "badge", "guest" => "1", "scope" => "members")
      expect(picker["data-action"]).to include("people-picker:pick->drop-role#picked")

      get manage_people_picker_search_path(params), headers: { "X-Requested-With" => "XMLHttpRequest" }
      row = Nokogiri::HTML(response.body).at_css("[data-people-picker-row='Person_#{performer.id}']")
      expect(row["disabled"]).to be_nil
      # The row names the act they already do (Tim, 2026-12-12).
      expect(row.text).to include("Already doing Act 1")

      get manage_casting_show_cast_path(production, show)
      doc = Nokogiri::HTML(response.body)
      bar = doc.at_css("[data-casting-phone-bar]")
      expect(bar["class"]).to include("md:hidden", "fixed", "bottom-0")
      expect(bar.at_css("#progress-fraction").text).to match(%r{\A1/\d+ \w+ cast\z})
      expect(doc.at_css('[data-action="click->drop-role#openReplaceSheet"]')).to be_present
    end
  end

  describe "assign role resolution (only this show's lineup is castable)" do
    it "remaps a stale production-role id onto the show's copy" do
      # A tab opened before the show materialized its lineup still posts
      # production role ids — the cast must land on the copy, not the default.
      post manage_casting_show_assign_person_path(production, show),
           params: { person_id: performer.id, role_id: variety.id }

      expect(response).to have_http_status(:ok)
      assignment = show.show_person_role_assignments.sole
      expect(assignment.role.show_id).to eq(show.id)
      expect(assignment.role.name).to eq("Variety")
      expect(assignment.role_id).not_to eq(variety.id)
    end

    it "refuses a role from elsewhere in the org instead of wedging progress" do
      other_show = create(:show, production: production)
      foreign_role = other_show.custom_roles.first

      post manage_casting_show_assign_person_path(production, show),
           params: { person_id: performer.id, role_id: foreign_role.id }

      expect(response).to have_http_status(:unprocessable_content)
      expect(JSON.parse(response.body)["error"]).to include("reload the page")
      expect(show.show_person_role_assignments.count).to eq(0)
    end
  end

  describe "assigning the same person to two acts" do
    it "works through the existing assign endpoint and counts 3 slots, not 4" do
      post manage_casting_show_assign_person_path(production, show),
           params: { person_id: performer.id, role_id: magic_one.id }
      expect(response).to have_http_status(:ok)

      post manage_casting_show_assign_person_path(production, show),
           params: { person_id: performer.id, role_id: magic_two.id }
      expect(response).to have_http_status(:ok)

      json = JSON.parse(response.body)
      expect(json["progress"]["role_count"]).to eq(3)
      expect(json["progress"]["assignment_count"]).to eq(2)

      expect(show.show_person_role_assignments.where(assignable: performer).count).to eq(2)
      expect(show.casting_progress).to include(total: 3, filled: 2)
      expect(show.fully_cast?).to be(false)
    end

    it "refuses to cast anyone into the intermission" do
      post manage_casting_show_assign_person_path(production, show),
           params: { person_id: performer.id, role_id: intermission.id }
      expect(response).to have_http_status(:unprocessable_content)
      expect(show.show_person_role_assignments.count).to eq(0)
    end
  end

  describe "cast notification variables" do
    before do
      create(:show_person_role_assignment, show: show, role: magic_one, assignable: performer)
      create(:show_person_role_assignment, show: show, role: magic_two, assignable: performer)
    end

    it "fills casting_unit with 'act' and role_names with the person's acts, same-named acts grouped" do
      post manage_casting_show_notify_path(production, show), params: {
        assignable_keys: [ "Person:#{performer.id}" ],
        cast_email_draft: {
          title: "Your {{casting_unit}} in {{production_name}}",
          body: "<div>Your {{casting_units}}: {{role_names}}</div>"
        }
      }

      msg = Message.order(:created_at).last
      expect(msg).to be_present
      expect(msg.subject).to eq("Your act in #{production.name}")
      expect(msg.body.to_plain_text).to include("Your acts: 2 acts as Magic (Acts 1 and 3)")
    end

    it "uses the act vocabulary in a removed-from-cast notice too" do
      post manage_casting_show_notify_path(production, show), params: {
        assignable_keys: [ "Person:#{performer.id}" ], cast_email_draft: { title: "Hi", body: "x" }
      }
      show.show_person_role_assignments.where(assignable: performer).destroy_all

      post manage_casting_show_notify_path(production, show), params: {
        removed_keys: [ "Person:#{performer.id}" ],
        removed_email_draft: { title: "Change to your {{casting_unit}}", body: "<div>Released: {{role_names}}</div>" }
      }

      msg = Message.order(:created_at).last
      expect(msg.subject).to eq("Change to your act")
      # Both of their acts were "Magic"; the notice names whichever was notified last
      expect(msg.body.to_plain_text).to match(/Released: Magic \(Act [13]\)/)
    end
  end

  describe "everywhere else the cast is shown" do
    before do
      # Copy-at-creation gave the show its own lineup; cast into its copies.
      magic_copies = show.custom_roles.where(name: "Magic").order(:position)
      create(:show_person_role_assignment, show: show, role: magic_copies.first, assignable: performer)
      create(:show_person_role_assignment, show: show, role: magic_copies.last, assignable: performer)
    end

    it "labels the casting index cast card with numbered acts and no slot for the break" do
      get manage_casting_production_path(production)
      expect(response).to have_http_status(:ok)
      expect(response.body).to include("Act 1 · Magic")
      expect(response.body).to include("Act 3 · Magic")
      expect(response.body).to include("Act 2 · Variety - Not Cast")
      expect(response.body).not_to include("Intermission - Not Cast")
    end

    it "labels the shows list cast summary the same way" do
      # view_mode "all" — the default by-month view only shows the current
      # month, and the factory show (1.week.from_now) crosses into next month
      # when this runs during the last week of a month.
      get manage_production_shows_path(production, view_mode: "all")
      expect(response).to have_http_status(:ok)
      expect(response.body).to include("Act 1 · Magic")
      expect(response.body).to include("Act 2 · Variety (not assigned)")
      expect(response.body).not_to include("Intermission (not assigned)")

      get manage_shows_path(view_mode: "all")
      expect(response).to have_http_status(:ok)
      expect(response.body).to include("Act 3 · Magic")
    end

    it "labels the finalized board and the performer's own show page" do
      show.finalize_casting!  # finalized shows are visible to performers
      get manage_casting_show_cast_path(production, show)
      expect(response).to have_http_status(:ok)
      expect(response.body).to include("Running Order Finalized")
      expect(response.body).to include("The running order for this show has been finalized")
      # The finalized view reads as the running order: number badges carry the
      # act numbers (no "Act 1 · Magic" labels), intermission divider in place
      expect(response.body).not_to include("Act 1 · Magic")
      expect(response.body).to include("Magic")
      expect(response.body).to include("Intermission")

      # The performer's page shows the night in order: numbered acts with
      # who's doing them, intermission as a divider
      get my_show_path(show)
      expect(response).to have_http_status(:ok)
      expect(response.body).to include("Running Order")
      expect(response.body).to include("Intermission")
      expect(response.body).to include(performer.name)
      expect(response.body).to include("Not cast yet") # Variety has no one
    end

    it "names the person once on the cast card's can't-make-it line, both acts grouped" do
      # Copy-at-creation gave the show its own lineup; vacancies point at its copies.
      magic_copies = show.custom_roles.where(name: "Magic").order(:position)
      create(:role_vacancy, show: show, role: magic_copies.first, vacated_by: performer, vacated_at: Time.current)
      create(:role_vacancy, show: show, role: magic_copies.last, vacated_by: performer, vacated_at: Time.current)

      get manage_casting_production_path(production)
      expect(response).to have_http_status(:ok)
      expect(response.body).to include("#{performer.name} in 2 acts as Magic (Acts 1 and 3)")
    end

    it "groups a person's same-named acts wherever their assignments are listed" do
      # A different act too, so the grouped and single forms sit side by side
      create(:show_person_role_assignment, show: show, role: variety, assignable: performer)

      # The Finalize & Notify picker: one line per person, all their acts
      get manage_casting_show_cast_path(production, show)
      expect(response).to have_http_status(:ok)
      expect(response.body).to include("2 acts as Magic (Acts 1 and 3), Variety (Act 2)")
      expect(response.body).to include("0 of 1 notified")

      # The performer's own list of shows
      show.finalize_casting!
      post handle_signin_path, params: { email_address: performer_user.email_address, password: password }
      get my_shows_path
      expect(response).to have_http_status(:ok)
      expect(response.body).to include("2 acts as Magic (Acts 1 and 3)")
      expect(response.body).to include("Variety (Act 2)")
      expect(response.body).not_to include("Act 3 · Magic")
    end
  end

  describe "show roles alongside the lineup (MC, Stage Kitten ×2)" do
    let!(:mc) { create(:role, production: production, name: "MC", standing: true, position: 4) }
    let!(:kittens) { create(:role, production: production, name: "Stage Kitten", standing: true, quantity: 2, position: 5) }

    it "renders them in their own section, unnumbered, without shifting the act numbers" do
      get manage_casting_show_cast_path(production, show)
      expect(response).to have_http_status(:ok)

      expect(response.body).to include("Show roles")
      expect(response.body).to include('data-role-name="Act 3 · Magic"')
      expect(response.body).not_to include('data-role-name="Act 4')
      expect(response.body).to include('data-role-name="MC"')
      expect(response.body).to include('data-role-name="Stage Kitten"')
      # Six castable slots, not all of them acts
      expect(response.body).to include("0 of 6 spots have been cast")
      expect(response.body).to include('data-drop-role-progress-unit-value="spots"')
      # The config bar reports the relationship to the default lineup — the
      # board below IS the running order, so no summary line
      expect(response.body).to include("default lineup")
      expect(response.body).to include("Add show role")
    end

    it "puts the show roles after the acts on the casting index cast card, behind a divider, whatever their position" do
      show # the lazy let — the card is the show's
      get manage_casting_production_path(production)
      expect(response).to have_http_status(:ok)
      body = response.body
      expect(body).to include('data-tooltip-text="Show roles"')
      expect(body.index("Act 3 · Magic - Not Cast")).to be < body.index("MC - Not Cast")
      expect(body.index("MC - Not Cast")).to be < body.index("Stage Kitten - Not Cast")

      # Even a show role created first (position 0) lists after the lineup
      mc.update!(position: -1)
      get manage_casting_production_path(production)
      expect(response.body.index("Act 1 · Magic - Not Cast")).to be < response.body.index("MC - Not Cast")
    end

    it "casts two people into the two-slot show role" do
      other = create(:person, user: create(:user, password: password)).tap { |p| org.people << p }
      post manage_casting_show_assign_person_path(production, show), params: { person_id: performer.id, role_id: kittens.id }
      expect(response).to have_http_status(:ok)
      post manage_casting_show_assign_person_path(production, show), params: { person_id: other.id, role_id: kittens.id }
      expect(response).to have_http_status(:ok)
      # Production role ids remap to the show's copy — the cast lands there
      kitten_copy = show.custom_roles.find_by(name: "Stage Kitten")
      expect(show.show_person_role_assignments.where(role: kitten_copy).count).to eq(2)
    end

    describe "the production role editor" do
      it "creates a show role from the Type select, keeping its slots" do
        post manage_create_casting_role_path(production), params: { role: { name: "Usher", category: "show_role", quantity: "3", restricted: "0" } }
        expect(response).to redirect_to(manage_casting_settings_section_path(production_id: production, section: "roles"))
        usher = production.roles.find_by(name: "Usher")
        expect(usher).to be_standing
        expect(usher.category).to eq("performing")
        expect(usher.quantity).to eq(3)
        expect(usher).not_to be_act
      end

      it "turns an act into a show role and back" do
        patch manage_update_casting_role_path(production, variety), params: { role: { name: "Variety", category: "show_role", quantity: "2", restricted: "0" } }
        expect(variety.reload).to be_standing
        expect(variety.quantity).to eq(2)

        patch manage_update_casting_role_path(production, variety), params: { role: { name: "Variety", category: "performing", quantity: "2", restricted: "0" } }
        expect(variety.reload).not_to be_standing
        expect(variety.quantity).to eq(1)
      end

      it "lists show roles after the lineup on the roles tab, with an Add show role button" do
        get manage_casting_settings_section_path(production_id: production, section: "roles")
        expect(response).to have_http_status(:ok)
        expect(response.body).to include("Add show role")
        expect(response.body).to include('data-role-standing="true"')
        expect(response.body.index("Stage Kitten")).to be > response.body.index('data-role-name="Act 3 · Magic"').to_i
      end
    end

    describe "a show's own lineup editor" do
      it "creates a show role and says so in the JSON" do
        # Start from an empty custom lineup; copy-at-creation already filled it (MC included).
        show.custom_roles.destroy_all
        post manage_show_roles_path(production, show),
             params: { show_role: { name: "MC", category: "show_role", quantity: 1 } }, as: :json
        expect(response).to have_http_status(:ok)
        expect(response.parsed_body.dig("role", "standing")).to be(true)
        expect(show.custom_roles.reload.first).to be_standing
      end
    end

    describe "cast notifications" do
      it "says 'role' to someone who only holds a show role, and 'act' to someone who performs" do
        create(:show_person_role_assignment, show: show, role: mc, assignable: performer)
        post manage_casting_show_notify_path(production, show), params: {
          assignable_keys: [ "Person:#{performer.id}" ],
          cast_email_draft: { title: "Your {{casting_unit}}: {{role_names}}", body: "<div>x</div>" }
        }
        expect(Message.order(:created_at).last.subject).to eq("Your role: MC")

        dancer = create(:person, user: create(:user, password: password)).tap { |p| org.people << p }
        create(:show_person_role_assignment, show: show, role: kittens, assignable: dancer)
        create(:show_person_role_assignment, show: show, role: magic_two, assignable: dancer)
        post manage_casting_show_notify_path(production, show), params: {
          assignable_keys: [ "Person:#{dancer.id}" ],
          cast_email_draft: { title: "Your {{casting_units}}: {{role_names}}", body: "<div>x</div>" }
        }
        expect(Message.order(:created_at).last.subject).to eq("Your acts: Stage Kitten, Magic (Act 3)")
      end
    end

    describe "copying the cast to a linked show" do
      it "carries the show-role flag onto the linked show's lineup" do
        linkage = EventLinkage.create!(production: production)
        show.update!(event_linkage: linkage, use_custom_roles: true)
        other = create(:show, production: production, event_linkage: linkage, date_and_time: show.date_and_time + 1.day, use_custom_roles: true)
        # Both shows auto-copied the default lineup; rebuild the exact lineups this spec is about.
        show.custom_roles.destroy_all
        other.custom_roles.destroy_all
        show.custom_roles.create!(name: "MC", standing: true, production: production, position: 0)
        show.custom_roles.create!(name: "Magic", production: production, position: 1)

        post manage_casting_show_copy_to_linked_path(production, show)
        expect(response).to have_http_status(:redirect)

        expect(other.custom_roles.reload.find_by(name: "MC")).to be_standing
        expect(other.custom_roles.find_by(name: "Magic")).not_to be_standing
      end
    end
  end

  # Production, 2026-11-23: a producer's Can't Make It on an act-based show
  # 404'd, because the act is the show's own role and the lookup only took
  # production roles. It now opens the vacancy, as a performer's own does.
  describe "a producer's Can't Make It on an act" do
    it "opens a vacancy for the act and goes to find a replacement" do
      act = show.custom_roles.find_by!(name: "Variety")
      create(:show_person_role_assignment, show: show, role: act, assignable: performer)

      expect {
        post manage_casting_show_create_vacancy_path(production, show),
             params: { role_id: act.id, assignable_type: "Person", assignable_id: performer.id }
      }.to change(RoleVacancy, :count).by(1)

      vacancy = RoleVacancy.last
      expect(vacancy).to have_attributes(show_id: show.id, role_id: act.id, vacated_by: performer, status: "open")
      expect(show.show_person_role_assignments.where(role: act, assignable: performer)).not_to exist
      expect(response).to redirect_to(manage_casting_vacancy_path(production, vacancy))
    end

    it "sends the producer back to the board when the act is no longer in the lineup" do
      post manage_casting_show_create_vacancy_path(production, show),
           params: { role_id: 0, assignable_type: "Person", assignable_id: performer.id }

      expect(response).to redirect_to(manage_casting_show_cast_path(production, show))
    end
  end

  describe "per-show lineup tweaks (custom roles) accept breaks only in act mode" do
    it "creates an intermission row for an act-based show" do
      # Copy-at-creation already filled the custom lineup; this spec wants it bare.
      show.custom_roles.destroy_all
      post manage_show_roles_path(production, show),
           params: { show_role: { name: "Intermission", category: "break", quantity: 1 } }, as: :json
      expect(response).to have_http_status(:ok)
      expect(show.custom_roles.reload.map(&:category)).to eq([ "break" ])
    end

    context "for a role-based production" do
      let(:production) { create(:production, organization: org, casting_mode: "role_based") }
      let!(:magic_one) { nil }
      let!(:variety) { nil }
      let!(:intermission) { nil }
      let!(:magic_two) { nil }

      it "quietly turns a break into a performing role" do
        show.update!(use_custom_roles: true)
        post manage_show_roles_path(production, show),
             params: { show_role: { name: "Intermission", category: "break", quantity: 1 } }, as: :json
        expect(response).to have_http_status(:ok)
        expect(show.custom_roles.reload.map(&:category)).to eq([ "performing" ])
      end
    end
  end

  describe "role-based productions are unchanged" do
    let(:production) { create(:production, organization: org, casting_mode: "role_based") }
    let!(:magic_one) { create(:role, production: production, name: "Magic", position: 0) }
    let!(:variety)   { create(:role, production: production, name: "Variety", position: 1) }
    let!(:intermission) { nil }
    let!(:magic_two) { nil }

    it "keeps the role vocabulary and plain names" do
      get manage_casting_show_cast_path(production, show)
      expect(response).to have_http_status(:ok)
      expect(response.body).to include('data-role-name="Magic"')
      expect(response.body).to include("0 of 2 roles have been cast")
      expect(response.body).to include("Casting settings")
      expect(response.body).not_to include("Cast this act")
      expect(response.body).to include('data-drop-role-unit-value="role"')
    end
  end

  describe "the pay-by-act nudge on the production's casting page" do
    context "on a Pro org" do
      let!(:org) { create(:organization, :pro, owner: owner) }

      it "nudges an act-based production that has no payout calculation yet, into the calculation wizard" do
        get manage_casting_production_path(production)
        expect(response).to have_http_status(:ok)
        expect(response.body).to include("Pay by act?")
        expect(response.body).to include("Set up per-act pay")
        expect(response.body).to include(ERB::Util.html_escape(manage_money_payout_calculation_wizard_start_path(
          production_id: production.id, return_to: manage_casting_production_path(production)
        )))
        expect(response.body).not_to include("preset=per_act")
      end

      it "goes quiet once a calculation is the production's default" do
        scheme = PayoutScheme.create!(organization: org, name: "Act Pay",
                                      rules: { "distribution" => { "method" => "per_act", "act_mode" => "simple", "per_act_rate" => 40 } })
        scheme.add_default_for_production!(production, effective_from: Date.current)

        get manage_casting_production_path(production)
        expect(response.body).not_to include("Pay by act?")
      end
    end

    it "never nudges an org without Money" do
      get manage_casting_production_path(production)
      expect(response).to have_http_status(:ok)
      expect(response.body).not_to include("Pay by act?")
    end
  end
end
