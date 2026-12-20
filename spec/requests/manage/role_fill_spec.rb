# frozen_string_literal: true

require "rails_helper"

# Who can fill a role or act: set on the production's own order, carried to
# its dates, and pointed out wherever someone is cast.
RSpec.describe "Who can fill it", type: :request do
  let(:owner) { create(:user, password: "Password123!") }
  let(:org) { create(:organization, :pro, owner: owner) }
  let(:production) { create(:production, organization: org, casting_mode: "act_based", name: "Bright Star Circus") }
  let(:xhr) { { "X-Requested-With" => "XMLHttpRequest" } }

  def person(name, does: [], pool: true)
    create(:person, name: name).tap do |someone|
      org.people << someone
      production.talent_pool.talent_pool_memberships.create!(member: someone) if pool
      CastingLabels.new(org).set!(someone, does: does) if does.any?
    end
  end
  let!(:june) { person("June", does: [ "Clown" ]) }
  let!(:theo) { person("Theo", does: [ "Magic" ]) }
  let!(:cass) { person("Cass", does: [ "Clown" ], pool: false) }
  let!(:priya) { person("Priya") }

  before do
    create(:organization_role, :manager, user: owner, organization: org)
    post handle_signin_path, params: { email_address: owner.email_address, password: "Password123!" }
  end

  def page = Nokogiri::HTML(response.body)
  def order = page.css("[data-role-id]").map { |row| row["data-role-name"] }
  def add(name, **params) = post(manage_create_casting_role_path(production), params: { role: { name: name, **params } }, headers: xhr)

  it "builds an order by name, keeps the act after the one it's like, and reads who can fill each" do
    add("Clown")
    add("Intermission", category: "break")
    add("Ringleader", category: "show_role")
    expect(order).to eq(%w[Ringleader Clown Intermission])

    clown = production.roles.find_by!(name: "Clown")
    get manage_edit_casting_role_path(production, clown), headers: xhr
    expect(page.at_css("input[name=fill][checked]")["value"]).to eq("anyone")

    patch manage_update_casting_role_path(production, clown), params: { role: { name: "Clown" }, fill: "does", does: %w[Clown Magic] }, headers: xhr
    expect(page.text).to include("Anyone who does clown or magic")
    expect(clown.reload.eligible_members).to eq([ june, theo ])
    expect(clown.eligible?(cass)).to be(true)
    expect(clown.eligible?(priya)).to be(false)

    post manage_create_casting_role_path(production), params: { like: clown.id }, headers: xhr
    expect(order).to eq(%w[Ringleader Clown Clown Intermission])
    expect(production.roles.reload.select { |role| role.name == "Clown" }.map(&:fill_key).uniq.size).to eq(1)

    # A name or the order, changed on its own, leaves who can fill it alone.
    patch manage_update_casting_role_path(production, clown), params: { role: { name: "Juggler" } }, headers: xhr
    expect(clown.reload).to have_attributes(name: "Juggler", fill_rule: "does", lineup_kind: "act")
    post manage_reorder_casting_roles_path(production), params: { role_ids: production.roles.map(&:id).reverse }, headers: xhr
    expect(order).to eq(%w[Ringleader Intermission Clown Juggler])
  end

  it "adds an act or a show role from one window, with everything about it at once" do
    get manage_new_casting_role_path(production), headers: xhr
    expect(page.css("[data-add-step]").map { |step| step["data-add-step"] }).to eq(%w[kind details])
    expect(page.at_css("[data-add-step=kind]").text.squish).to include("An act", "A show role")
    expect(page.at_css("#add-role-form")["hidden"]).to be_present

    post manage_create_casting_role_path(production), params: { role: { name: "Ringleader", category: "show_role", quantity: 2 }, fill: "chosen", person_ids: [ june.id ] }, headers: xhr
    post manage_create_casting_role_path(production), params: { role: { name: "Clown", category: "performing", quantity: 1 }, fill: "does", does: %w[Clown] }, headers: xhr
    expect(production.roles.find_by!(name: "Ringleader")).to have_attributes(lineup_kind: "show_role", quantity: 2, fill_rule: "chosen")
    expect(production.roles.find_by!(name: "Clown")).to have_attributes(lineup_kind: "act", quantity: 1, fill_rule: "does")

    expect { post manage_create_casting_role_path(production), params: { role: { name: "Magic", category: "performing" }, fill: "chosen" }, headers: xhr }.not_to change(Role, :count)
    expect(response.parsed_body["error"]).to eq("Choose at least one person.")

    production.update!(casting_mode: "role_based")
    get manage_new_casting_role_path(production), headers: xhr
    expect(page.css("[data-add-step]").map { |step| step["data-add-step"] }).to eq(%w[details])
    expect(page.at_css("#add-role-form")["hidden"]).to be_nil
  end

  it "needs an answer to go with the choice, and says which" do
    add("Clown")
    clown = production.roles.first
    patch manage_update_casting_role_path(production, clown), params: { fill: "chosen", person_ids: [ "" ] }, headers: xhr
    expect(response).to have_http_status(:unprocessable_content)
    expect(response.parsed_body["error"]).to eq("Choose at least one person.")

    stranger = create(:person, name: "Stranger")
    patch manage_update_casting_role_path(production, clown), params: { fill: "chosen", person_ids: [ cass.id, stranger.id ] }, headers: xhr
    expect(clown.reload.eligible_members).to eq([ cass ])
    expect(page.text).to include("These people: Cass")

    patch manage_update_casting_role_path(production, clown), params: { fill: "anyone" }, headers: xhr
    expect(clown.reload).not_to be_narrowed
    expect(RoleEligibility.where(role: clown)).to be_empty

    add("")
    expect(response.parsed_body["error"]).to be_present
  end

  it "carries to a new date, is pointed out when someone else is cast, and lets them be" do
    add("Clown")
    patch manage_update_casting_role_path(production, production.roles.first), params: { fill: "does", does: %w[Clown] }, headers: xhr
    show = create(:show, production: production, date_and_time: 1.week.from_now)
    act = show.custom_roles.first
    expect(act.fill_key).to eq(production.roles.first.fill_key)

    get manage_casting_show_choose_path(production, show, role_id: act.id)
    expect(page.text.squish).to include("Anyone who does clown can fill this.")
    post manage_casting_show_assign_person_path(production, show), params: { person_id: priya.id, role_id: act.id }
    expect(response).to have_http_status(:unprocessable_content)
    expect(response.parsed_body["error"]).to eq("Priya is not on the list of who can fill Clown.")
    post manage_casting_show_assign_person_path(production, show), params: { person_id: priya.id, role_id: act.id, force: true }
    expect(response).to have_http_status(:ok)
    expect(show.show_person_role_assignments.map(&:assignable)).to eq([ priya ])
    post manage_casting_show_remove_person_path(production, show), params: { assignment_id: show.show_person_role_assignments.first.id }

    # One date's own answer, from its role form.
    get manage_edit_casting_show_role_path(production, show, act), headers: xhr
    expect(page.css("input[name='does[]'][checked]").map { |box| box["value"] }).to eq([ "Clown" ])
    patch manage_update_casting_show_role_path(production, show, act), params: { fill: "chosen", does: [], person_ids: [ theo.id ] }, headers: xhr
    # Changed from its window on the cast page, which draws itself again
    expect(response).to have_http_status(:no_content)
    expect([ act.reload.fill_rule, act.fill_person_ids ]).to eq([ "chosen", [ theo.id ] ])
    expect(production.roles.first.fill_rule).to eq("does")
  end

  it "forgets a thing people do when it leaves the list" do
    add("Clown")
    clown = production.roles.first
    patch manage_update_casting_role_path(production, clown), params: { fill: "does", does: %w[Clown] }, headers: xhr
    org.casting_labels.find_by!(name: "Clown").destroy!
    expect(clown.reload.fill_rule).to eq("anyone")
  end

  it "keeps a lineup and uses it on another production, adding to what's there" do
    add("Clown")
    add("Intermission", category: "break")
    patch manage_update_casting_role_path(production, production.roles.first), params: { fill: "does", does: %w[Clown] }, headers: xhr
    post manage_casting_saved_lineups_path(production), params: { name: "Two acts" }
    post manage_casting_saved_lineups_path(production), params: { name: "two acts" }
    lineup = org.saved_lineups.sole

    other = create(:production, organization: org, casting_mode: "act_based")
    other.roles.create!(name: "Opener")
    get manage_casting_order_path(other)
    expect(response.body).to include("Use a saved lineup", "two acts")
    post manage_use_casting_saved_lineup_path(other, lineup)
    expect(other.roles.reload.map(&:name)).to eq(%w[Opener Clown Intermission])
    expect(other.roles.second.fill_rule).to eq("does")

    by_roles = create(:production, organization: org)
    get manage_casting_order_path(by_roles)
    expect(response.body).not_to include("Use saved roles")
    post manage_use_casting_saved_lineup_path(by_roles, lineup)
    expect(response).to have_http_status(:not_found)

    delete manage_casting_saved_lineup_path(other, lineup)
    expect(org.saved_lineups).to be_empty
    expect(other.roles.count).to eq(3)
  end

  it "says who comes out of a role that's deleted, and deletes a whole production's" do
    production.update!(casting_mode: "role_based")
    add("Host", quantity: 2)
    host = production.roles.first
    expect(host.quantity).to eq(2)
    add("Host")
    expect(response.parsed_body["error"]).to eq("There is already a role called Host.")
    show = create(:show, production: production, date_and_time: 1.week.from_now)
    create(:show_person_role_assignment, show: show, role: host, assignable: june)
    patch manage_update_casting_role_path(production, host), params: { fill: "does", does: %w[Host] }, headers: xhr
    expect(response.body).to include("1 person is cast in it on dates still to come, and comes out of it.")
    delete manage_destroy_casting_role_path(production, host)
    expect(show.show_person_role_assignments.count).to eq(0)
  end
end
