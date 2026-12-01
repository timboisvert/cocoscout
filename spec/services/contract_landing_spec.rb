# frozen_string_literal: true

require "rails_helper"

# A contract lands in the contractor's own organization (Tim, 2026-11-30):
# one is made for a contractor who runs none; someone who runs one chooses.
RSpec.describe ContractLanding do
  let!(:owner) { create(:user) }
  let!(:venue) { create(:organization, :pro, owner: owner, name: "Stars and Garters") }
  let!(:user) { create(:user) }
  let!(:person) { create(:person, user: user, name: "inbox.athena").tap { |p| user.update!(default_person: p) } }
  let!(:contractor) { create(:contractor, organization: venue, person: person, name: "It Left The Group Chat") }
  let!(:production) { create(:production, organization: venue, production_type: "third_party", name: "It Left The Group Chat") }
  # Going live is what lands it (Contract#offer_to_connect), so each example
  # sets the scene before it first reads the contract.
  let(:contract) do
    create(:contract, :active, organization: venue, production: production, contractor: contractor,
                               contractor_name: "Athena Someone", contractor_email: contractor.email)
  end

  it "makes an organization named from the contractor record, connects the contract, and tells nobody" do
    expect { contract }.to change(Organization, :count).by(1).and change(Notification, :count).by(0)

    theirs = Organization.find_by!(owner: user)
    expect(theirs.name).to eq("It Left The Group Chat")
    expect(theirs).to be_made_for_contractor
    expect(theirs).not_to be_on_paid_plan
    expect(theirs.manageable_by?(user)).to be(true)

    connection = contract.connections.sole
    expect(connection).to be_connected
    expect(connection.linked_organization).to eq(theirs)
    expect(connection.linked_production.name).to eq("It Left The Group Chat")
    expect(OpenSections.contracts_with(theirs)).to contain_exactly(contract)
    expect(described_class.unopened_organization_for(user)).to eq(theirs)
  end

  it "doesn't count the contract's production toward the Producer plan's one production" do
    contract
    theirs = Organization.find_by!(owner: user)

    expect(theirs.at_production_limit?).to be(false)
    expect(theirs.productions.create(name: "Their own show")).to be_persisted
  end

  it "lands nothing by itself for someone who runs an organization: they choose" do
    mine = create(:organization, owner: user, name: "Carded")
    create(:organization_role, :manager, user: user, organization: mine)

    expect { contract }.not_to change(Organization, :count)
    expect(described_class.arrive!(contract)).to be_nil
    expect(contract.connections).to be_empty
  end

  it "lands nothing for a contractor with no sign-in, and lands once they have one" do
    person.update!(user: nil)
    expect { contract }.not_to change(Organization, :count)
    expect(described_class.arrive!(contract)).to be_nil

    person.update!(user: user)
    expect(described_class.arrive!(contract.reload)).to be_present
    expect { described_class.arrive!(contract.reload) }.not_to change(Organization, :count)
  end

  it "lands nothing while the contract isn't live" do
    draft = create(:contract, organization: venue, production: production, contractor: contractor, contractor_name: "Athena Someone")
    expect(described_class.arrive!(draft)).to be_nil
    expect(Organization.where(owner: user)).to be_empty
  end

  it "connects at once when the contractor chooses an organization: there is no request to answer" do
    mine = create(:organization, owner: user, name: "Carded")
    create(:organization_role, :manager, user: user, organization: mine)

    connection = ContractConnections.request!(contract: contract, user: user, organization: mine, new_production_name: "Carded")
    expect(connection).to be_connected
    expect(connection.linked_production.organization).to eq(mine)
  end

describe "a contract sent for the contractor's signature" do
  let(:unsigned) do
    create(:contract, organization: venue, production: production, contractor: contractor, contractor_name: "Athena Someone",
                      signing_mode: :esign, signing_state: :awaiting_send)
  end

  def send!
    unsigned.update!(signing_state: :out_for_signature, signing_token: SecureRandom.urlsafe_base64(24), sent_for_signature_at: Time.current)
  end

  it "gets its place in an organization made for them, to be read and signed there, before any date goes anywhere" do
    unsigned
    expect { send! }.to change(Organization, :count).by(1).and change(Notification, :count).by(0)

    theirs = Organization.find_by!(owner: user)
    expect(theirs).to be_made_for_contractor
    expect(unsigned.connections.sole).to have_attributes(status: "placed", linked_organization: theirs, linked_production: nil)
    expect(theirs.productions).to be_empty
    expect(OpenSections.contracts_with(theirs)).to contain_exactly(unsigned)
    expect(OpenSections.from_others?(theirs, :contracts)).to be(true)
    expect(OpenSections.from_others?(theirs, :money)).to be(false)
  end

  it "connects there when it goes live: the production is made and the dates arrive" do
    send!
    theirs = Organization.find_by!(owner: user)

    expect { unsigned.update!(status: "active") }.not_to change(Organization, :count)
    expect(unsigned.connections.sole).to be_connected
    expect(theirs.productions.pluck(:name)).to eq([ "It Left The Group Chat" ])
  end

  it "leaves the organization's Contracts while the request is pulled back, and returns when it is sent again" do
    send!
    theirs = Organization.find_by!(owner: user)
    unsigned.update!(signing_state: :awaiting_send)
    expect(OpenSections.contracts_with(theirs)).to be_empty

    expect { send! }.not_to change(ContractConnection, :count)
    expect(OpenSections.contracts_with(theirs)).to contain_exactly(unsigned)
  end

  it "places nothing for someone who runs an organization of their own: they choose once it is live" do
    mine = create(:organization, owner: user, name: "Carded")
    create(:organization_role, :manager, user: user, organization: mine)

    expect { send! }.not_to change(ContractConnection, :count)
  end
end

describe "a later contract from the same sender" do
  let!(:location) { create(:location, organization: venue) }
  let!(:mine) { create(:organization, owner: user, name: "Carded") }
  let(:night) { 3.weeks.from_now.in_time_zone(venue.time_zone).change(hour: 20, min: 0) }

  before { create(:organization_role, :manager, user: user, organization: mine) }

  def booked!(a_contract, a_production, at)
    rental = a_contract.space_rentals.create!(location: location, starts_at: at, ends_at: at + 2.hours, confirmed: true)
    a_production.shows.create!(date_and_time: at, duration_minutes: 120, location: location, space_rental: rental)
  end

  def later!(for_production: production)
    create(:contract, :active, organization: venue, production: for_production, contractor: contractor,
                               contractor_name: "Athena Someone", contractor_email: contractor.email)
  end

  it "goes to the organization chosen last time, into the same production when it is for the same show" do
    booked!(contract, production, night)
    first = ContractConnections.request!(contract: contract, user: user, organization: mine, new_production_name: "Group Chat")

    later = later!
    connection = later.connections.sole
    expect(connection).to be_connected
    expect(connection.linked_organization).to eq(mine)
    expect(connection.linked_production).to eq(first.linked_production)
    expect(mine.productions.count).to eq(1)
  end

  it "gets a production of its own there when it is for another show" do
    ContractConnections.request!(contract: contract, user: user, organization: mine, new_production_name: "Group Chat")
    other = create(:production, organization: venue, production_type: "third_party", name: "Another Show")

    connection = later!(for_production: other).connections.sole
    expect(connection.linked_organization).to eq(mine)
    expect(connection.linked_production.name).to eq("Another Show")
  end

  it "waits for the contractor when the same show's production has dates of its own to line up" do
    first = ContractConnections.request!(contract: contract, user: user, organization: mine, new_production_name: "Group Chat")
    first.linked_production.shows.create!(date_and_time: night + 1.day, duration_minutes: 90, event_type: "show",
                                         location: create(:location, organization: mine))
    later = create(:contract, organization: venue, production: production, contractor: contractor, contractor_name: "Athena Someone")
    booked!(later, production, night + 2.days)
    later.update!(status: "active")

    expect(later.connections).to be_empty
    # They are offered it, as anyone who runs an organization is, and choose on the connect pages.
    expect(later.reload.connect_offered_at).to be_present
    expect(ContractConnections.can_request?(user, later)).to be(true)
  end

  it "follows the contract when it was moved: the next one goes where it is now" do
    ContractConnections.request!(contract: contract, user: user, organization: mine, new_production_name: "Group Chat")
    elsewhere = create(:organization, owner: user, name: "Another Company")
    ContractConnections.move!(contract: contract, user: user, organization: elsewhere, new_production_name: "Group Chat")

    expect(later!.connections.sole.linked_organization).to eq(elsewhere)
  end

  it "never follows another sender's contract, or another contractor's" do
    ContractConnections.request!(contract: contract, user: user, organization: mine, new_production_name: "Group Chat")
    elsewhere = create(:organization, :pro, name: "The Annoyance")
    theirs = create(:contract, :active, organization: elsewhere, production: create(:production, organization: elsewhere, production_type: "third_party"),
                                        contractor: create(:contractor, organization: elsewhere, person: person))

    expect(theirs.connections).to be_empty
  end
end
end
