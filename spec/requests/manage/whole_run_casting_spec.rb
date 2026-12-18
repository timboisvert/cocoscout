# frozen_string_literal: true

require "rails_helper"

# The same cast for the whole run: cast once, every coming date follows,
# and a cover steps in on one date.
RSpec.describe "Casting a whole run", type: :request do
  let(:password) { "Password123!" }
  let(:owner) { create(:user, password: password) }
  let!(:org) { create(:organization, :pro, owner: owner) }
  let!(:owner_role) { create(:organization_role, :manager, user: owner, organization: org) }
  let!(:production) { create(:production, organization: org, name: "The Glass Menagerie", cast_for: "run", casting_setup_completed: true) }
  let!(:tom) { create(:role, production: production, name: "Tom", position: 1, quantity: 1) }
  let!(:laura) { create(:role, production: production, name: "Laura", position: 2, quantity: 1) }
  let!(:friday) { create(:show, production: production, casting_enabled: true, date_and_time: 2.weeks.from_now.change(hour: 20)) }
  let!(:saturday) { create(:show, production: production, casting_enabled: true, date_and_time: 2.weeks.from_now.change(hour: 20) + 1.day) }
  let!(:past) { create(:show, production: production, casting_enabled: true, date_and_time: 1.week.ago) }
  let!(:dex) { create(:person, name: "Dex Harlow").tap { |one| org.people << one } }
  let!(:felix) { create(:person, name: "Felix Grant").tap { |one| org.people << one } }
  let!(:ines) { create(:person, name: "Ines Laurent").tap { |one| org.people << one } }

  before { post handle_signin_path, params: { email_address: owner.email_address, password: password } }

  def doc = Nokogiri::HTML(response.body)
  def cast_of(show, role) = show.show_person_role_assignments.where(role: role).map(&:assignable)

  it "is a choice in set-up" do
    fresh = create(:production, organization: org, name: "New Play")
    post manage_casting_setup_save_path(fresh), params: { way: "run" }
    expect(fresh.reload).to have_attributes(cast_for: "run", casting_mode: "role_based", casting_state: :on)
    expect(fresh).to be_cast_for_run
  end

  it "keeps whoever already holds a role on every coming date when the production starts casting its run" do
    production.update!(cast_for: "date")
    [ friday, saturday ].each { |show| show.show_person_role_assignments.create!(role: tom, assignable: dex) }
    friday.show_person_role_assignments.create!(role: laura, assignable: ines)

    patch manage_update_casting_settings_path(production), params: { production: { cast_for: "run" } }

    expect(production.reload).to be_cast_for_run
    expect(production.run_casts.cast.map { |one| [ one.role, one.person ] }).to eq([ [ tom, dex ] ])
    expect(cast_of(friday, laura)).to eq([ ines ])
  end

  it "casts every coming date at once, and leaves the past alone" do
    patch manage_casting_run_role_path(production, tom), params: { cast_ids: [ dex.id ], cover_ids: [ felix.id ] }

    expect(response).to redirect_to(manage_casting_production_path(production))
    expect(cast_of(friday, tom)).to eq([ dex ])
    expect(cast_of(saturday, tom)).to eq([ dex ])
    expect(cast_of(past, tom)).to be_empty
    expect(production.run_casts.covers.map(&:person)).to eq([ felix ])

    get manage_casting_production_path(production)
    row = doc.at_css("[data-run-role='#{tom.id}']")
    expect(row.text.squish).to include("Tom", "Dex Harlow", "Felix Grant", "Every date")
    expect(doc.at_css("[data-run-role='#{laura.id}']").text).to include("Choose the cast", "Choose a cover")
  end

  it "reaches every coming date when the cast changes, and keeps a finalized date as it is" do
    WholeRun.new(production).set!(tom, cast_ids: [ dex.id ], cover_ids: [])
    saturday.finalize_casting!

    patch manage_casting_run_role_path(production, tom), params: { cast_ids: [ ines.id ] }

    expect(cast_of(friday, tom)).to eq([ ines ])
    expect(cast_of(saturday, tom)).to eq([ dex ])
  end

  it "lets a cover step in on one date and give it back" do
    WholeRun.new(production).set!(tom, cast_ids: [ dex.id ], cover_ids: [ felix.id ])

    post manage_casting_run_step_in_path(production, tom), params: { show_id: friday.id, out_id: dex.id, cover_id: felix.id }
    expect(cast_of(friday, tom)).to eq([ felix ])
    expect(cast_of(saturday, tom)).to eq([ dex ])

    get manage_casting_production_path(production)
    expect(doc.at_css("[data-run-role='#{tom.id}']").text).to include("Felix covers #{friday.date_and_time.strftime('%A, %B %-d')}")

    # Saving the role again does not undo the cover's date
    patch manage_casting_run_role_path(production, tom), params: { cast_ids: [ dex.id ], cover_ids: [ felix.id ] }
    expect(cast_of(friday, tom)).to eq([ felix ])

    post manage_casting_run_step_out_path(production, tom), params: { show_id: friday.id, cover_id: felix.id }
    expect(cast_of(friday, tom)).to eq([ dex ])
  end

  it "gives a date added later the run's cast" do
    WholeRun.new(production).set!(tom, cast_ids: [ dex.id ], cover_ids: [])
    added = create(:show, production: production, casting_enabled: true, date_and_time: 5.weeks.from_now)
    expect(cast_of(added, tom)).to eq([ dex ])
  end

  it "notifies each person once, with every date, and marks them notified" do
    dex.update!(user: create(:user))
    WholeRun.new(production).set!(tom, cast_ids: [ dex.id ], cover_ids: [])
    WholeRun.new(production).set!(laura, cast_ids: [ ines.id ], cover_ids: [])

    expect(MessageService).to receive(:send_direct).once.and_call_original
    post manage_casting_run_notify_path(production)

    expect(flash[:notice]).to eq("1 person was notified of their dates.")
    expect(ShowCastNotification.where(show: [ friday, saturday ], assignable: dex).count).to eq(2)
  end

  it "is not offered on a production cast date by date" do
    production.update!(cast_for: "date")
    patch manage_casting_run_role_path(production, tom), params: { cast_ids: [ dex.id ] }
    expect(response).to redirect_to(manage_casting_production_path(production))
    expect(cast_of(friday, tom)).to be_empty
    get manage_casting_production_path(production)
    expect(doc.at_css("[data-whole-run]")).to be_nil
  end
end
