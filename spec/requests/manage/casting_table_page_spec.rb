# frozen_string_literal: true

require "rails_helper"

# The casting table, full screen: started from a window on the list, with its
# dates and people changed in a window on the table.
RSpec.describe "The casting table page", type: :request do
  let(:password) { "Password123!" }
  let(:owner) { create(:user, password: password) }
  let!(:org) { create(:organization, :pro, owner: owner) }
  let!(:owner_role) { create(:organization_role, :manager, user: owner, organization: org) }
  let!(:production) { create(:production, organization: org, name: "Variety Hour") }
  let!(:host) { create(:role, production: production, name: "Host", position: 1, quantity: 1) }
  let!(:first) { create(:show, production: production, casting_enabled: true, date_and_time: 2.weeks.from_now.change(hour: 20)) }
  let!(:second) { create(:show, production: production, casting_enabled: true, date_and_time: 3.weeks.from_now.change(hour: 20)) }
  let!(:ada) { create(:person, name: "Ada Actor").tap { |one| org.people << one } }
  let!(:bo) { create(:person, name: "Bo Player").tap { |one| org.people << one } }

  before do
    production.talent_pool.talent_pool_memberships.create!(member: ada)
    post handle_signin_path, params: { email_address: owner.email_address, password: password }
  end

  def doc = Nokogiri::HTML(response.body)

  def table_with(shows: [ first, second ], people: [ ada, bo ], status: "draft")
    CastingTable.create!(organization: org, created_by: owner, name: "Spring", status: status).tap do |table|
      table.casting_table_productions.create!(production: production)
      shows.each { |show| table.casting_table_events.create!(show: show) }
      people.each { |person| table.casting_table_members.create!(memberable: person) }
    end
  end

  describe "starting one" do
    it "offers the window on the list, and the production's dates and pools" do
      get manage_casting_tables_path
      expect(doc.at_css("#new-casting-table-form")["action"]).to eq(manage_create_casting_table_path)
      expect(response.body).to include("New casting table", "Open the table")

      get manage_casting_table_options_path, params: { production_id: production.id }
      expect(response).to have_http_status(:ok)
      expect(doc.css("input[name='show_ids[]']").map { |box| box["value"] }).to eq([ first.id.to_s, second.id.to_s ])
      expect(doc.text).to include("Not cast", "1 person", "You can add a date or a person on the table at any time.")
    end

    it "opens a table with the dates chosen and the people in the pools chosen" do
      post manage_create_casting_table_path, params: { name: "January", production_id: production.id, show_ids: [ first.id ], pool_ids: [ production.talent_pool.id ] }

      table = org.casting_tables.find_by!(name: "January")
      expect(response).to redirect_to(manage_casting_table_path(table))
      expect(table.shows).to eq([ first ])
      expect(table.casting_table_members.pluck(:memberable_id)).to eq([ ada.id ])
      expect(table.created_by).to eq(owner)
    end

    it "needs a date" do
      expect { post manage_create_casting_table_path, params: { production_id: production.id } }.not_to change(CastingTable, :count)
      expect(flash[:alert]).to eq("Choose at least one date for the table.")
    end
  end

  describe "the table" do
    it "is full screen, with a square for each person on each date" do
      table = table_with
      get manage_casting_table_path(table)

      expect(response.body).not_to include('id="sidebar"')
      expect(doc.css("[data-casting-table-grid] [data-square]").size).to eq(4)
      expect(doc.text).to include("Spring", "Variety Hour · Draft", "0 of 2 spots cast", "Review and finalize", "Dates and people")
      expect(doc.at_css("[data-casting-table-grid] thead th").text).to include("2 people")
    end

    it "puts the dates down the side when asked, and remembers it" do
      table = table_with
      get manage_casting_table_path(table, by: "dates")
      expect(doc.at_css("[data-casting-table-grid] thead th").text).to include("2 dates")
      get manage_casting_table_path(table)
      expect(doc.at_css("[data-casting-table-grid] thead th").text).to include("2 dates")
    end

    it "lists what to check, and counts a finalized table's cast once" do
      table = table_with
      create(:show_availability, show: first, available_entity: ada, status: :unavailable)
      role = first.available_roles.find_by!(name: "Host")
      post manage_casting_table_assign_path(table), params: { show_id: first.id, assignable_type: "Person", assignable_id: ada.id, role_id: role.id, force: true }, as: :json
      body = JSON.parse(response.body)
      expect(body).to include("checks" => 1, "head" => "1 of 1", "tally" => "1 of 2 spots cast, 1 of them here")
      expect(body["checks_html"]).to include("Ada Actor")

      post manage_casting_table_finalize_path(table), params: { notify: "0" }
      expect(table.reload).to be_finalized
      expect(table.finalized_by).to eq(owner)
      get manage_casting_table_path(table)
      expect(doc.text).to include("1 of 2 spots cast", "Variety Hour · Finalized")
      expect(doc.text).not_to include("Dates and people")
      expect(doc.at_css("[data-head='#{first.id}']").text).to eq("1 of 1")
    end
  end

  describe "dates and people" do
    it "takes off what is unchecked, discarding what was chosen for it, and adds what is checked" do
      table = table_with(shows: [ first ], people: [ ada ])
      role = first.available_roles.find_by!(name: "Host")
      table.casting_table_draft_assignments.create!(show: first, role: role, assignable: ada)

      patch manage_casting_table_contents_path(table), params: { show_ids: [ second.id ], person_ids: [ bo.id ] }

      expect(response).to redirect_to(manage_casting_table_path(table))
      expect(flash[:notice]).to eq("1 choice was discarded with what you took off the table.")
      expect(table.reload.shows).to eq([ second ])
      expect(table.casting_table_members.pluck(:memberable_id)).to eq([ bo.id ])
      expect(table.casting_table_draft_assignments).to be_empty
    end

    it "keeps at least one date" do
      table = table_with
      patch manage_casting_table_contents_path(table), params: { person_ids: [ ada.id ] }
      expect(flash[:alert]).to eq("A casting table needs at least one date.")
      expect(table.reload.shows.size).to eq(2)
    end
  end
end
