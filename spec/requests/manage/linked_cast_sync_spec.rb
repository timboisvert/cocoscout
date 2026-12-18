# frozen_string_literal: true

require "rails_helper"

# Linked dates keep one cast (Tim, 2026-12-18): a change to one changes the
# others at once, with no bar and no copy button. A date can be cast on its
# own from the window the link mark opens.
RSpec.describe "Linked dates keep one cast", type: :request do
  let(:password) { "Password123!" }
  let(:owner) { create(:user, password: password) }
  let!(:org) { create(:organization, :pro, owner: owner) }
  let!(:owner_role) { create(:organization_role, :manager, user: owner, organization: org) }
  let(:production) { create(:production, organization: org, casting_mode: "act_based", casting_setup_completed: true) }
  let!(:magic)   { create(:role, production: production, name: "Magic", position: 0) }
  let!(:variety) { create(:role, production: production, name: "Variety", position: 1) }
  let(:linkage) { EventLinkage.create!(production: production) }
  let(:early) { create(:show, production: production, date_and_time: 2.weeks.from_now, event_linkage: linkage) }
  let(:late)  { create(:show, production: production, date_and_time: 2.weeks.from_now + 2.hours, event_linkage: linkage) }
  let(:ada) { create(:person, name: "Ada Lark").tap { |p| org.people << p } }
  let(:bo)  { create(:person, name: "Bo Finch").tap { |p| org.people << p } }

  before do
    [ ada, bo ].each { |person| create(:talent_pool_membership, talent_pool: production.talent_pool, member: person) }
    early; late
    post handle_signin_path, params: { email_address: owner.email_address, password: password }
  end

  def act(show, name) = show.available_roles.find_by!(name: name)
  def who(show) = show.show_person_role_assignments.reload.map { |one| [ one.role.name, one.assignable&.name || one.guest_name ] }.sort
  def page = Nokogiri::HTML(response.body)

  it "casts and takes out on every linked date at once, and says so with one small mark" do
    post manage_casting_show_assign_person_path(production, early), params: { role_id: act(early, "Magic").id, person_id: ada.id }
    expect(response).to have_http_status(:ok)
    expect(who(early)).to eq([ [ "Magic", "Ada Lark" ] ])
    expect(who(late)).to eq([ [ "Magic", "Ada Lark" ] ])

    # From the other date too
    post manage_casting_show_assign_person_path(production, late), params: { role_id: act(late, "Variety").id, person_id: bo.id }
    expect(who(early)).to eq([ [ "Magic", "Ada Lark" ], [ "Variety", "Bo Finch" ] ])

    get manage_casting_show_cast_path(production, early)
    expect(page.at_css("[data-linked-mark]")["data-linked-mark"]).to eq("synced")
    expect(page.at_css("[data-linked-differs]")).to be_nil
    expect(response.body).not_to include("Copy this date to them")
    expect(page.at_css("#linked-dates-#{early.id}").text.squish).to include("Linked dates", late.date_and_time.strftime("%A, %B %-d"), "Same cast", "Keep this date’s cast the same as its linked dates")
  end

  it "leaves a person who was already cast in the same spot as they were" do
    kept = create(:show_person_role_assignment, show: late, role: act(late, "Magic"), assignable: ada)
    post manage_casting_show_assign_person_path(production, early), params: { role_id: act(early, "Magic").id, person_id: ada.id }

    expect(late.show_person_role_assignments.reload.map(&:id)).to eq([ kept.id ])
  end

  it "casts a date on its own once its switch is off, and brings the others into line when it is switched on again" do
    patch manage_casting_show_settings_path(production, early), params: { show: { sync_linked_casting: "0" }, return_to: "cast" }
    expect(response).to redirect_to(manage_casting_show_cast_path(production, early))
    expect(early.reload.syncs_linked_casting?).to be(false)

    post manage_casting_show_assign_person_path(production, early), params: { role_id: act(early, "Magic").id, person_id: ada.id }
    expect(who(late)).to eq([])
    # And nothing the other date does reaches this one
    post manage_casting_show_assign_person_path(production, late), params: { role_id: act(late, "Variety").id, person_id: bo.id }
    expect(who(early)).to eq([ [ "Magic", "Ada Lark" ] ])

    get manage_casting_show_cast_path(production, early)
    expect(page.at_css("[data-linked-mark]")["data-linked-mark"]).to eq("own")
    expect(page.at_css("#linked-dates-#{early.id}").text.squish).to include("Cast on its own", "Switching this on replaces the linked dates’ roles and cast with this date’s.")

    patch manage_casting_show_settings_path(production, early), params: { show: { sync_linked_casting: "1" } }
    expect(who(late)).to eq([ [ "Magic", "Ada Lark" ] ])
  end

  it "is a production's setting, on unless changed" do
    expect(production.sync_linked_casting?).to be(true)
    get manage_casting_settings_path(production)
    expect(page.at_css("[data-settings-card='linked']").text.squish).to include("Keep the cast the same on linked dates")

    patch manage_update_casting_settings_path(production), params: { production: { sync_linked_casting: "0" } }
    expect(production.reload.sync_linked_casting?).to be(false)
    post manage_casting_show_assign_person_path(production, early), params: { role_id: act(early, "Magic").id, person_id: ada.id }
    expect(who(late)).to eq([])
  end
end
