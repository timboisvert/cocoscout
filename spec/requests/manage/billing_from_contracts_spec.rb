# frozen_string_literal: true

require "rails_helper"

# Billing's plan summary (Tim, 2026-12-06, on Dan Feltey's organization): a
# box beside Events this month and Productions that says how many
# productions and courses came from other organizations' contracts, and that
# they don't count toward the plan; and the Producer plan described in full,
# across the page.
RSpec.describe "Billing: what came from contracts", type: :request, landing: false do
  let(:password) { "Password123!" }
  let!(:venue) { create(:organization, :pro, owner: create(:user), name: "Stars and Garters") }
  let!(:user) { create(:user, password: password) }
  let!(:person) { create(:person, user: user, name: "Dan Feltey").tap { |p| user.update!(default_person: p) } }
  let!(:mine) { create(:organization, owner: user, name: "Dan Feltey") }
  let!(:contractor) { create(:contractor, organization: venue, person: person, name: "Dan Feltey") }

  before do
    create(:organization_role, :manager, user: user, organization: mine)
    post handle_signin_path, params: { email_address: user.email_address, password: password }
    get manage_path
  end

  # A contract of the venue's, connected to a production of Dan's.
  def connect(name, course: false)
    theirs = create(:production, organization: venue, name: name, production_type: course ? "course" : "in_house")
    contract = create(:contract, :active, organization: venue, production: theirs, contractor: contractor,
                                          contractor_name: contractor.name, contractor_email: contractor.email)
    create(:course_offering, production: theirs, contract: contract, title: name) if course
    here = create(:production, organization: mine, name: name)
    ContractConnection.create!(organization: venue, contract: contract, linked_organization: mine, linked_production: here,
                               requested_by: user, status: "connected")
    here
  end

  def box
    Nokogiri::HTML(response.body).at_css("[data-from-contracts]")&.text&.squish
  end

  it "has no box until something comes from a contract, and describes the Producer plan in full" do
    create(:production, organization: mine, name: "My own show")
    get section_manage_organization_path(mine, section: "billing")

    expect(box).to be_nil
    expect(mine.from_contracts_counts).to eq(productions: 0, courses: 0, organizations: 0)
    text = Nokogiri::HTML(response.body).text.squish
    expect(text).to include("Producer is for solo producers and small teams, and it has everything to run a production",
                            "It includes 1 production and 6 events per month.")
    expect(text).not_to include("Upgrade any time to unlock the full toolkit")
  end

  it "counts the productions and courses from contracts, apart from the plan's own production count" do
    connect("The Late Show")
    connect("Second Stage")
    connect("Card Magic for Beginners", course: true)
    connect("Long Gone").update!(archived_at: 1.day.ago)
    create(:production, organization: mine, name: "My own show")

    expect(mine.from_contracts_counts).to eq(productions: 2, courses: 1, organizations: 1)
    expect(mine.productions_counting_toward_limit.count).to eq(1)

    get section_manage_organization_path(mine, section: "billing")
    expect(box).to eq("From contracts 3 2 productions and 1 course are here under contract with another organization. " \
                      "They don't count toward your productions, and their contract dates don't count toward your events this month.")
  end

  it "speaks of one in the singular" do
    connect("Card Magic for Beginners", course: true)

    get section_manage_organization_path(mine, section: "billing")
    expect(box).to eq("From contracts 1 1 course is here under contract with another organization. " \
                      "It doesn't count toward your productions, and its contract dates don't count toward your events this month.")
  end
end
