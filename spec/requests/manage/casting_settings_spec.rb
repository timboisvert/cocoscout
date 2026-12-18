# frozen_string_literal: true

require "rails_helper"

RSpec.describe "Manage::CastingSettings", type: :request do
  let(:password) { "Password123!" }
  let(:owner) { create(:user, password: password) }
  let!(:org) { create(:organization, :pro, owner: owner) }
  let!(:owner_role) { create(:organization_role, :manager, user: owner, organization: org) }
  let!(:production) { create(:production, organization: org, casting_setup_completed: true) }

  before { post handle_signin_path, params: { email_address: owner.email_address, password: password } }

  it "opens on How you cast, with the other sections down the side" do
    get manage_casting_settings_path(production)

    expect(response).to have_http_status(:ok)
    expect(response.body).to include("Casting in this production", "Who you cast from")
    expect(response.body).to include(manage_casting_order_path(production))
    expect(response.body).to include(manage_casting_talent_pool_path(production))
  end

  it "sends the old roles section to the page the roles are on now" do
    production.roles.create!(name: "Host")
    get manage_casting_settings_section_path(production_id: production, section: "roles")
    expect(response).to redirect_to(manage_casting_order_path(production))

    get manage_casting_order_path(production)

    expect(response).to have_http_status(:ok)
    expect(response.body).to include("Host")
  end

  it "sends the old talent pool section to Who you cast from" do
    get manage_casting_settings_section_path(production_id: production, section: "talent_pool")

    expect(response).to redirect_to(manage_casting_talent_pool_path(production))
  end

  it "sends an unknown section back to the default" do
    get manage_casting_settings_section_path(production_id: production, section: "nope")

    expect(response).to redirect_to(manage_casting_settings_path(production))
  end

  describe "casting style" do
    it "offers the roles / acts choice in Casting Settings" do
      get manage_casting_settings_path(production)

      expect(response.body).to include("Roles or acts")
      expect(response.body).to include('name="production[casting_mode]"')
      expect(response.body).to include("Switching keeps everyone who is cast.")
      expect(response.body).to include("one act per person")
    end

    it "updates the casting mode" do
      patch manage_casting_settings_path(production), params: { production: { casting_mode: "act_based" } }

      expect(response).to redirect_to(manage_casting_settings_path(production))
      expect(production.reload).to be_act_based
    end

    context "with a role-based lineup already cast for the coming weeks" do
      let!(:show) { create(:show, production: production, date_and_time: 3.days.from_now) }
      let!(:dancer) { production.roles.create!(name: "Dancer", quantity: 3, position: 0) }
      let!(:host)   { production.roles.create!(name: "Host", quantity: 1, position: 1) }
      let!(:people) { (1..3).map { |i| create(:person, name: "Dancer #{i}").tap { |p| org.people << p } } }
      let!(:mc)     { create(:person, name: "The MC").tap { |p| org.people << p } }

      before do
        people.each_with_index { |p, i| create(:show_person_role_assignment, show: show, role: dancer, assignable: p, position: i + 1) }
        create(:show_person_role_assignment, show: show, role: host, assignable: mc, position: 1)
      end

      it "switching to acts splits each multi-person role into one act per person, cast kept" do
        patch manage_casting_settings_path(production), params: { production: { casting_mode: "act_based" } }

        expect(response).to redirect_to(manage_casting_settings_path(production))
        lineup = production.roles.production_roles.reload
        expect(lineup.map(&:name)).to eq(%w[Dancer Dancer Dancer Host])
        expect(lineup.map(&:quantity)).to all(eq(1))
        cast = show.show_person_role_assignments.reload.includes(:role)
        expect(cast.size).to eq(4)
        expect(cast.group_by(&:role_id).values.map(&:size)).to all(eq(1))
        people.each { |p| expect(cast.find { |a| a.assignable == p }.role.name).to eq("Dancer") }
        expect(cast.find { |a| a.assignable == mc }.role).to eq(host)
      end

      it "then lists the numbered acts, by name, on the Lineup tab" do
        patch manage_casting_settings_path(production), params: { production: { casting_mode: "act_based" } }
        get manage_casting_order_path(production)

        expect(response).to have_http_status(:ok)
        expect(response.body.scan(/tabular-nums">(\d+)</).flatten).to eq(%w[1 2 3 4])
        expect(response.body.scan(/data-role-name="([^"]+)"/).flatten).to eq(%w[Dancer Dancer Dancer Host])
      end

      it "switching back to roles folds the Dancer acts into Dancer ×3 again, everyone in a slot, and role edits work" do
        patch manage_casting_settings_path(production), params: { production: { casting_mode: "act_based" } }
        expect(production.roles.production_roles.reload.count).to eq(4)

        patch manage_casting_settings_path(production), params: { production: { casting_mode: "role_based" } }

        expect(production.reload).to be_role_based
        lineup = production.roles.production_roles.reload
        expect(lineup.map { |r| [ r.id, r.name, r.position, r.quantity ] }).to eq([ [ dancer.id, "Dancer", 0, 3 ], [ host.id, "Host", 1, 1 ] ])
        cast = show.show_person_role_assignments.reload.includes(:role)
        expect(cast.size).to eq(4)
        expect(cast.select { |a| a.role_id == dancer.id }.map(&:position)).to contain_exactly(1, 2, 3)
        expect(cast.select { |a| a.role_id == dancer.id }.map(&:assignable)).to match_array(people)

        # a role-based lineup holds one role per name, so renaming and reordering validate again
        patch manage_update_casting_role_path(production, dancer), params: { role: { name: "Dancer", quantity: 3, category: "performing" } }
        expect(response).to redirect_to(manage_casting_order_path(production))
        expect(flash[:alert]).to be_nil
      end

      it "an act lineup whose repeated names aren't in a row gets suffixed names back in role mode" do
        patch manage_casting_settings_path(production), params: { production: { casting_mode: "act_based" } }
        production.roles.production_roles.reload.find_by(position: 1).update_columns(name: "Solo")
        expect(production.roles.production_roles.reload.map(&:name)).to eq(%w[Dancer Solo Dancer Host])

        patch manage_casting_settings_path(production), params: { production: { casting_mode: "role_based" } }

        expect(production.roles.production_roles.reload.map { |r| [ r.name, r.quantity ] }).to eq([ [ "Dancer", 1 ], [ "Solo", 1 ], [ "Dancer (2)", 1 ], [ "Host", 1 ] ])
        expect(production.roles.production_roles.reload).to all(be_valid)
      end

      it "does not touch the lineup when the mode is saved unchanged" do
        patch manage_casting_settings_path(production), params: { production: { casting_mode: "role_based" } }

        expect(dancer.reload.quantity).to eq(3)
        expect(production.roles.production_roles.reload.count).to eq(2)
      end
    end

    it "drops an unknown casting mode instead of raising" do
      patch manage_casting_settings_path(production), params: { production: { casting_mode: "sideways" } }

      expect(response).to redirect_to(manage_casting_settings_path(production))
      expect(production.reload).to be_role_based
    end

    it "calls the roles page Running order for an act-based production" do
      production.update!(casting_mode: "act_based")

      get manage_casting_order_path(production)

      expect(response).to have_http_status(:ok)
      expect(response.body).to include("Running order")
      # One Add button, with a menu of what can be added
      added = Nokogiri::HTML(response.body).at_css("[data-order-add]")
      expect(added.at_css("button").text.squish).to eq("Add")
      expect(added.css("[role='menu'] [role='menuitem']").map { |item| item.text.squish }).to eq([ "An act", "A show role", "A show", "An intermission", "A segment" ])
      expect(response.body).not_to include("Add a role")

      get manage_casting_settings_path(production)
      expect(response.body).to match(%r{>\s*Running order\s*</span>\s*</a>})
    end

    it "numbers acts and shows intermissions as dividers" do
      production.update!(casting_mode: "act_based")
      production.roles.create!(name: "Magic", position: 0)
      production.roles.create!(name: "Intermission", category: "break", position: 1)
      production.roles.create!(name: "Magic", position: 2)

      get manage_casting_order_path(production)

      expect(response).to have_http_status(:ok)
      expect(response.body).to include("Delete Intermission?")
      expect(response.body.scan(/tabular-nums">(\d+)</).flatten).to eq(%w[1 2])
    end

    it "creates an intermission as a break in an act-based production" do
      production.update!(casting_mode: "act_based")

      post manage_create_casting_role_path(production),
           params: { role: { name: "Intermission", category: "break", quantity: "3" }, fill: "does", does: [ "Magic" ] }

      role = production.roles.find_by(name: "Intermission")
      expect(role.category).to eq("break")
      expect(role.quantity).to eq(1)
      expect(role).not_to be_narrowed
    end

    it "turns a break into a performing role in a role-based production" do
      post manage_create_casting_role_path(production),
           params: { role: { name: "Pause", category: "break", quantity: "2" } }

      role = production.roles.find_by(name: "Pause")
      expect(role.category).to eq("performing")
      expect(role.quantity).to eq(2)
    end

    it "calls the roles page Roles for a role-based production" do
      get manage_casting_order_path(production)

      expect(response.body).to include("Add a role")
      expect(response.body).not_to include("Intermission", "Show role")

      get manage_casting_settings_path(production)
      expect(response.body).to match(%r{>\s*Roles\s*</span>\s*</a>})
    end

    # The line of prose above the tabs is gone (Tim, 2026-11-18: "Why is
    # that there?"): the Roles tab's own card says which it is.
    it "says nothing above the tabs about how the production casts" do
      get manage_casting_settings_path(production)
      expect(response.body).not_to include("casts by roles", "casts by acts")
    end
  end

  describe "ways in" do
    let(:settings_path) { manage_casting_settings_path(production) }
    let!(:show) { create(:show, production: production) }

    it "links from the production's casting board, the date's board, and the date's own settings" do
      get manage_casting_production_path(production)
      expect(response).to have_http_status(:ok)
      expect(response.body).to include(settings_path)

      get manage_casting_show_cast_path(production, show)
      expect(response).to have_http_status(:ok)
      # The way in from a date's board is its own casting settings, which
      # name the production's.
      expect(response.body).to include(manage_casting_show_settings_path(production, show))
      get manage_casting_show_settings_path(production, show)
      expect(response.body).to include("Change them for every date", settings_path)
    end

    it "opens the lineups kept to use again from Lineups on the org casting page" do
      org.saved_lineups.create!(name: "Burlesque night", act_based: true, items: [
        { "name" => "Host", "kind" => "show_role", "quantity" => 1, "fill" => "anyone", "ids" => [] },
        { "name" => "Fan dance", "kind" => "act", "quantity" => 1, "fill" => "anyone", "ids" => [] } ])

      get manage_casting_path
      expect(response).to have_http_status(:ok)
      expect(response.body).to include("Lineups", "Roles and acts to reuse", manage_casting_lineups_path)

      get manage_casting_lineups_path
      expect(response).to have_http_status(:ok)
      expect(response.body).to include("Burlesque night", "2 acts", "Host and Fan dance")
      expect(response.body).not_to include("Roles &amp; Acts")

      # The address the list of productions had
      get "/manage/casting/roles"
      expect(response).to redirect_to("/manage/casting/lineups")

      delete manage_casting_lineup_path(org.saved_lineups.first)
      expect(response).to redirect_to(manage_casting_lineups_path)
      expect(org.saved_lineups.count).to eq(0)
    end
  end
end
