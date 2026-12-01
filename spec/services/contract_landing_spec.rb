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
end
