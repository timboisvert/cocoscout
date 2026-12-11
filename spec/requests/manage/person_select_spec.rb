# frozen_string_literal: true

require "rails_helper"

# The person selector (shared/person_select) and its list
# (Manage::PeoplePickerController#choose): one source's people, A to Z, 30
# at a time, narrowed by what's typed, with who the page already has
# grayed, only ever the organization's own people (and, for "anyone",
# people on CocoScout outside it with no email shown).
RSpec.describe "Manage person selector", type: :request do
  let(:password) { "Password123!" }
  let(:owner) { create(:user, password: password) }
  let!(:org) { create(:organization, :pro, owner: owner) }
  let!(:owner_role) { create(:organization_role, :manager, user: owner, organization: org) }
  let!(:production) { create(:production, organization: org) }
  let!(:andie) { create(:person, name: "Andie Nash", email: "andie@example.com").tap { |p| org.people << p } }
  let!(:bea) { create(:person, name: "bea Brown", email: "bea@example.com", user: create(:user)).tap { |p| org.people << p } }
  let!(:carl) { create(:person, name: "Carl Cole", email: "carl@example.com").tap { |p| org.people << p } }
  let!(:outsider) { create(:person, name: "Andie Outside", email: "andie@elsewhere.com", user: create(:user)) }
  let(:other_org) { create(:organization) }
  let!(:stranger) { create(:person, name: "Andie Stranger", email: "stranger@example.com").tap { |p| other_org.people << p } }

  before { post handle_signin_path, params: { email_address: owner.email_address, password: password } }

  def choose(params)
    get manage_people_picker_choose_path(params), headers: { "X-Requested-With" => "XMLHttpRequest" }
    expect(response).to have_http_status(:ok)
    Nokogiri::HTML(response.body)
  end

  def rows(doc)
    doc.css("[data-person-select-row]").map { |row| JSON.parse(row["data-person"]) }
  end

  it "lists the staff A to Z with the roles they're qualified for" do
    usher = create(:house_role, organization: org, name: "Usher")
    bar = create(:house_role, organization: org, name: "Bar")
    member = create(:organization_staff_member, organization: org, person: andie)
    create(:staff_role_qualification, organization_staff_member: member, house_role: usher)
    create(:staff_role_qualification, organization_staff_member: member, house_role: bar)
    create(:organization_staff_member, organization: org, person: bea)
    create(:organization_staff_member, :archived, organization: org, person: carl)
    create(:organization_staff_member, organization: other_org, person: stranger)

    doc = choose(from: "staff")
    expect(doc.at_css("[data-person-select-count]").text.squish).to eq("2 people on staff, A to Z")
    expect(rows(doc).map { |r| r["name"] }).to eq([ "Andie Nash", "bea Brown" ])
    expect(rows(doc).first).to include("id" => andie.id, "initials" => andie.initials, "detail" => "Bar, Usher")
    expect(rows(doc).last["detail"]).to eq("On staff")
    expect(doc.at_css("[data-person-select-row]")["role"]).to eq("radio")
    expect(choose(from: "staff", multiple: "1").at_css("[data-person-select-row]")["role"]).to eq("checkbox")
  end

  it "narrows by name or email and says how many match" do
    doc = choose(from: "contacts", q: "andie")
    expect(rows(doc).map { |r| r["id"] }).to eq([ andie.id ])
    expect(doc.at_css("[data-person-select-count]").text.squish).to eq("1 person in your contacts matches")
    expect(rows(choose(from: "contacts", q: "carl@"))).to eq([ { "id" => carl.id, "name" => "Carl Cole", "initials" => carl.initials, "detail" => "carl@example.com", "headshotUrl" => nil } ])
    expect(choose(from: "contacts", q: "zed").text).to include("Nobody in your contacts matches")
  end

  it "shows 30 at a time, with the next page's rows alone" do
    31.times { |i| org.people << create(:person, name: format("Zed %02d", i)) }
    doc = choose(from: "contacts")
    expect(rows(doc).size).to eq(30)
    expect(doc.at_css("[data-person-select-count]").text).to include("34 people in your contacts")
    more = doc.at_css("[data-person-select-more] button")
    expect(more.text.squish).to eq("Show 4 more")
    expect(more["data-page"]).to eq("2")

    page2 = choose(from: "contacts", page: 2)
    expect(rows(page2).map { |r| r["name"] }).to eq([ "Zed 27", "Zed 28", "Zed 29", "Zed 30" ])
    expect(page2.at_css("[data-person-select-count]")).to be_nil
    expect(page2.at_css("[data-person-select-more]")).to be_nil
  end

  it "grays who the page already has" do
    doc = choose(from: "contacts", exclude: [ bea.id ], exclude_label: "Already on this stipend")
    row = doc.at_css("[data-person-select-row='#{bea.id}']")
    expect(row["disabled"]).to be_present
    expect(row["data-action"]).to be_nil
    expect(row.text).to include("Already on this stipend")
    expect(doc.at_css("[data-person-select-row='#{andie.id}']")["data-action"]).to eq("click->person-select#toggle")
  end

  it "lists a production's talent pool, and the team as those with an account" do
    pool = production.talent_pool || create(:talent_pool, production: production)
    TalentPoolMembership.create!(talent_pool: pool, member: carl)
    expect(rows(choose(from: "pool", production_id: production.id)).map { |r| r["id"] }).to eq([ carl.id ])
    expect(rows(choose(from: "team")).map { |r| r["id"] }).to eq([ bea.id ])
  end

  it "finds people outside the organization for anyone, without their email" do
    doc = choose(from: "anyone", q: "andie")
    ids = rows(doc).map { |r| r["id"] }
    expect(ids.first).to eq(andie.id)
    expect(ids.drop(1)).to contain_exactly(outsider.id, stranger.id)
    expect(doc.text).to include("On CocoScout, outside your organization")
    expect(doc.text).not_to include("andie@elsewhere.com")
    expect(doc.text).not_to include("stranger@example.com")
    expect(rows(choose(from: "contacts", q: "andie")).map { |r| r["id"] }).not_to include(outsider.id)
  end

  it "never lists another organization's people" do
    expect(rows(choose(from: "contacts", q: "stranger"))).to be_empty
    other_production = create(:production, organization: other_org)
    get manage_people_picker_choose_path(from: "pool", production_id: other_production.id), headers: { "X-Requested-With" => "XMLHttpRequest" }
    expect(response).to have_http_status(:not_found)
  end

  it "renders the field with who's chosen, and the sheet that lists them" do
    stipend_like = render_selector(name: "stipend[person_id]", from: "staff", chosen: andie, label: "Choose someone on staff")
    expect(stipend_like.at_css("input[type=hidden][name='stipend[person_id]']")["value"]).to eq(andie.id.to_s)
    expect(stipend_like.at_css("[data-person-select-target=field]").text).to include("Andie Nash", "Change")
    expect(stipend_like.at_css("[data-person-select-target=sheet]")["hidden"]).not_to be_nil

    several = render_selector(name: "message[to]", from: %w[staff pool contacts], multiple: true, chosen: [ andie, bea ])
    expect(several.css("input[type=hidden][name='message[to][]']").map { |i| i["value"] }).to eq([ andie.id.to_s, bea.id.to_s ])
    expect(several.css("[data-person-select-target=chip]").map { |c| c.text.squish }).to eq([ "Staff", "Talent pool", "All contacts" ])
    expect(several.at_css("[data-person-select-target=chip]")["aria-pressed"]).to eq("true")
  end

  it "chooses who a stipend and an advance are for" do
    org.update!(stipends_enabled: true)
    create(:organization_staff_member, organization: org, person: andie)
    get manage_new_staffing_stipend_path
    expect(response).to have_http_status(:ok)
    field = Nokogiri::HTML(response.body).at_css("[data-controller=person-select]")
    expect(field["data-person-select-source-value"]).to eq("staff")
    expect(field.at_css("input[type=hidden][name='stipend[person_id]']")["value"]).to eq("")
    expect(field.text).to include("Choose someone on staff")

    pool = production.talent_pool || create(:talent_pool, production: production)
    TalentPoolMembership.create!(talent_pool: pool, member: carl)
    get manage_new_money_production_advance_path(production)
    expect(response).to have_http_status(:ok)
    field = Nokogiri::HTML(response.body).at_css("[data-controller=person-select]")
    expect(field["data-person-select-source-value"]).to eq("pool")
    expect(field["data-person-select-production-id-value"]).to eq(production.id.to_s)
    expect(field.at_css("input[type=hidden][name='person_advance[person_id]']")).to be_present
  end

  def render_selector(locals)
    Current.organization = org
    html = ApplicationController.render(partial: "shared/person_select", locals: locals)
    Nokogiri::HTML(html)
  ensure
    Current.organization = nil
  end
end
