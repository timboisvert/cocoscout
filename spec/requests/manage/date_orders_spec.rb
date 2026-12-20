# frozen_string_literal: true

require "rails_helper"

# One date's own running order (or its own roles), edited on the same page as
# the production's: reorder, add, rename, delete, and go back to the
# production's. Nothing here changes the production or its other dates.
RSpec.describe "Manage::DateOrders", type: :request do
  let(:password) { "Password123!" }
  let(:owner) { create(:user, password: password) }
  let!(:org) { create(:organization, :pro, owner: owner) }
  let!(:owner_role) { create(:organization_role, :manager, user: owner, organization: org) }
  let(:production) { create(:production, organization: org, casting_mode: "act_based") }

  let!(:magic)   { create(:role, production: production, name: "Magic", position: 0) }
  let!(:variety) { create(:role, production: production, name: "Variety", position: 1) }
  let!(:mc)      { create(:role, production: production, name: "MC", standing: true, position: 2) }

  let(:show) { create(:show, production: production) }
  let(:performer) { create(:person, name: "Trixie Tassels").tap { |p| org.people << p } }
  let(:xhr) { { "X-Requested-With" => "XMLHttpRequest" } }

  before { post handle_signin_path, params: { email_address: owner.email_address, password: password } }

  def acts(of = show) = of.custom_roles.reload.order(:position, :created_at).reject(&:standing?).map(&:name)
  def copy(name) = show.custom_roles.find_by(name: name)

  # The running order is changed on the cast page (Tim, 2026-12-20: "get rid of this /order page")
  it "sends the old order page to the cast page, where the date's own order is changed" do
    get manage_casting_show_order_path(production, show)
    expect(response).to redirect_to(manage_casting_show_cast_path(production, show))

    get manage_casting_show_cast_path(production, show)
    expect(response).to have_http_status(:ok)
    expect(response.body).to include(manage_update_casting_show_role_path(production, show, copy("Magic")), "data-order-role", "role-grip")
    expect(response.body).not_to include("Save as a lineup to reuse")
  end

  it "reorders the acts, drawn again with their new numbers" do
    post manage_reorder_casting_show_roles_path(production, show), params: { role_ids: [ copy("MC").id, copy("Variety").id, copy("Magic").id ] }, headers: xhr

    # The board draws itself again (casting#board)
    expect(response).to have_http_status(:no_content)
    expect(acts).to eq(%w[Variety Magic])
    get manage_casting_show_board_path(production, show), headers: xhr
    rows = response.parsed_body["roles_html"]
    expect(rows.index("data-order-role=\"#{copy('Variety').id}\"")).to be < rows.index("data-order-role=\"#{copy('Magic').id}\"")
    expect(production.roles.production_roles.map(&:name)).to eq(%w[Magic Variety MC])
  end

  it "adds an act, an intermission, and a show role with how many" do
    post manage_create_casting_show_role_path(production, show), params: { role: { name: "Juggling", category: "performing" } }
    post manage_create_casting_show_role_path(production, show), params: { role: { name: "Intermission", category: "break" } }
    post manage_create_casting_show_role_path(production, show), params: { role: { name: "Stage Kitten", category: "show_role", quantity: 2 } }

    expect(acts).to eq(%w[Magic Variety Juggling Intermission])
    expect(copy("Intermission")).to be_break
    expect(copy("Stage Kitten")).to have_attributes(standing: true, quantity: 2, show_id: show.id)
    expect(production.roles.production_roles.count).to eq(3)
  end

  it "adds another like one, right after it, and with its cast only when asked" do
    create(:show_person_role_assignment, show: show, role: copy("Magic"), assignable: performer)

    post manage_create_casting_show_role_path(production, show), params: { like: copy("Magic").id }
    expect(acts).to eq(%w[Magic Magic Variety])
    expect(show.show_person_role_assignments.count).to eq(1)

    post manage_create_casting_show_role_path(production, show), params: { like: copy("Magic").id, with_cast: "1" }
    expect(acts).to eq(%w[Magic Magic Magic Variety])
    expect(show.show_person_role_assignments.reload.map(&:assignable).uniq).to eq([ performer ])
    expect(show.show_person_role_assignments.count).to eq(2)
  end

  it "renames an act, and resizes a show role" do
    patch manage_update_casting_show_role_path(production, show, copy("Magic")), params: { role: { name: "Grand Illusion" } }
    patch manage_update_casting_show_role_path(production, show, copy("MC")), params: { role: { quantity: 2 } }

    expect(acts).to eq([ "Grand Illusion", "Variety" ])
    expect(copy("MC").quantity).to eq(2)
    expect(magic.reload.name).to eq("Magic")
  end

  it "won't make a role smaller than its cast" do
    copy("MC").update!(quantity: 2)
    [ performer, create(:person).tap { |p| org.people << p } ].each { |person| create(:show_person_role_assignment, show: show, role: copy("MC"), assignable: person) }

    patch manage_update_casting_show_role_path(production, show, copy("MC")), params: { role: { quantity: 1 } }, headers: xhr

    expect(response).to have_http_status(:unprocessable_content)
    expect(response.parsed_body["error"]).to include("2 people are cast as MC")
    expect(copy("MC").quantity).to eq(2)
  end

  it "deletes an act with whoever is cast in it, on this date only" do
    create(:show_person_role_assignment, show: show, role: copy("Magic"), assignable: performer)
    get manage_casting_show_cast_path(production, show)
    expect(response.body).to include("Trixie Tassels is cast in it")

    delete manage_destroy_casting_show_role_path(production, show, copy("Magic"))

    expect(response).to redirect_to(manage_casting_show_cast_path(production, show))
    expect(acts).to eq(%w[Variety])
    expect(show.show_person_role_assignments.count).to eq(0)
    expect(magic.reload).to be_present
  end

  describe "going back to the production's order" do
    before do
      create(:show_person_role_assignment, show: show, role: copy("Magic"), assignable: performer)
      extra = show.custom_roles.create!(name: "Juggling", production: production, position: 10)
      create(:show_person_role_assignment, show: show, role: extra, assignable: create(:person, name: "Jolly Juggler").tap { |p| org.people << p })
    end

    it "says who comes out before it's done" do
      get manage_casting_show_cast_path(production, show)

      expect(response.body).to include("Use the production’s running order again")
      expect(response.body).to include("Jolly Juggler (Juggling (Act 3)) comes out of the cast")
    end

    it "keeps whoever the production's order has a match for" do
      post manage_reset_casting_show_order_path(production, show)

      expect(response).to redirect_to(manage_casting_show_cast_path(production, show))
      expect(acts).to eq(%w[Magic Variety])
      expect(show.show_person_role_assignments.reload.map { |cast| [ cast.assignable, cast.role.name ] }).to eq([ [ performer, "Magic" ] ])
      expect(show.reload.running_order_matches_default?).to be(true)
    end
  end

  describe "a date that still uses the production's own (made before dates copied it)" do
    let(:legacy) do
      create(:show, production: production).tap do |date|
        date.custom_roles.destroy_all
        date.update_columns(use_custom_roles: false)
      end
    end

    it "gets its own copy at the first change, with its cast, and the production is untouched" do
      cast = create(:show_person_role_assignment, show: legacy, role: magic, assignable: performer)

      patch manage_update_casting_show_role_path(production, legacy, magic), params: { role: { name: "Grand Illusion" } }

      expect(legacy.reload.use_custom_roles).to be(true)
      expect(acts(legacy)).to eq([ "Grand Illusion", "Variety" ])
      expect(cast.reload.role).to have_attributes(show_id: legacy.id, name: "Grand Illusion")
      expect(magic.reload.name).to eq("Magic")
    end

    it "reorders and deletes by the production's ids, which the page was drawn with" do
      post manage_reorder_casting_show_roles_path(production, legacy), params: { role_ids: [ variety.id, magic.id, mc.id ] }
      expect(acts(legacy)).to eq(%w[Variety Magic])

      delete manage_destroy_casting_show_role_path(production, legacy, magic)
      expect(acts(legacy)).to eq(%w[Variety])
      expect(production.roles.production_roles.count).to eq(3)
    end

    it "refuses a role from another date" do
      other = create(:show, production: production).custom_roles.first

      delete manage_destroy_casting_show_role_path(production, legacy, other)

      expect(response).to have_http_status(:not_found)
    end
  end

  describe "a date cast by roles" do
    let(:plays) { create(:production, organization: org, casting_mode: "role_based") }
    let!(:host) { create(:role, production: plays, name: "Host", position: 0) }
    let(:night) { create(:show, production: plays) }

    it "takes its own roles at the first change, and goes back to the production's with its cast" do
      cast = create(:show_person_role_assignment, show: night, role: host, assignable: performer)

      post manage_create_casting_show_role_path(plays, night), params: { role: { name: "Door", quantity: 2 } }
      expect(night.reload.use_custom_roles).to be(true)
      expect(night.custom_roles.order(:position).map(&:name)).to eq(%w[Host Door])
      expect(cast.reload.role.show_id).to eq(night.id)
      expect(plays.roles.production_roles.map(&:name)).to eq(%w[Host])

      post manage_reset_casting_show_order_path(plays, night)
      expect(night.reload.use_custom_roles).to be(false)
      expect(night.show_person_role_assignments.map { |one| [ one.assignable, one.role ] }).to eq([ [ performer, host ] ])
    end
  end

  it "is not for someone who only looks" do
    viewer = create(:user, password: password)
    create(:organization_role, user: viewer, organization: org, company_role: "viewer")
    delete signout_path rescue nil
    post handle_signin_path, params: { email_address: viewer.email_address, password: password }

    post manage_create_casting_show_role_path(production, show), params: { role: { name: "Juggling", category: "performing" } }

    expect(show.custom_roles.reload.map(&:name)).not_to include("Juggling")
  end
end
