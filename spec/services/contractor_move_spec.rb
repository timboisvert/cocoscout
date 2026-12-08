# frozen_string_literal: true

require "rails_helper"

# The pass that moves the contractors who were here before contracts landed
# by themselves (Tim, 2026-11-30). `landing: false` leaves their contracts
# unconnected, as they were before.
RSpec.describe ContractorMove, landing: false do
  let!(:owner) { create(:user) }
  let!(:venue) { create(:organization, :pro, owner: owner, name: "Stars and Garters") }

  def contractor_with_contract!(name, signs_in: true, show: name)
    user = signs_in ? create(:user) : nil
    person = create(:person, user: user, name: "person-of-#{name.parameterize}")
    user&.update!(default_person: person)
    contractor = create(:contractor, organization: venue, person: person, name: name)
    production = create(:production, organization: venue, production_type: "third_party", name: show)
    contract = create(:contract, :active, organization: venue, production: production, contractor: contractor, contractor_name: name)
    [ user, contractor, contract ]
  end

  def another_contract!(contractor, show)
    production = create(:production, organization: venue, production_type: "third_party", name: show)
    create(:contract, :active, organization: venue, production: production, contractor: contractor, contractor_name: contractor.name)
  end

  let!(:solo) { contractor_with_contract!("Sophomoric Songs") }
  let!(:busy) { contractor_with_contract!("Dan Feltey", show: "Inevitable") }
  let!(:busy_second) { another_contract!(busy[1], "The Magic Toybox") }
  let!(:runs_one) do
    contractor_with_contract!("Yas, and! Comedy", show: "Carded").tap do |user, _, _|
      create(:organization_role, :manager, user: user, organization: create(:organization, owner: user, name: "Carded"))
    end
  end
  # Someone who runs several organizations is the only one left to choose.
  let!(:runs_two) do
    contractor_with_contract!("Second City Works", show: "Works in Progress").tap do |user, _, _|
      [ "Works", "Works Touring" ].each { |name| create(:organization_role, :manager, user: user, organization: create(:organization, owner: user, name: name)) }
    end
  end
  let!(:no_sign_in) { contractor_with_contract!("Butterface", signs_in: false) }

  before { allow(ContractLanding).to receive(:arrive!).and_call_original }

  it "says what it would do for each live contract, and writes nothing" do
    plan = nil
    expect { plan = described_class.plan }.not_to change(Organization, :count)

    by_contract = plan.index_by(&:contract)
    expect(by_contract[solo[2]]).to have_attributes(outcome: :makes, organization_name: "Sophomoric Songs")
    expect(by_contract[busy[2]]).to have_attributes(outcome: :makes, organization_name: "Dan Feltey")
    expect(by_contract[busy_second]).to have_attributes(outcome: :joins, organization_name: "Dan Feltey")
    expect(by_contract[runs_one[2]]).to have_attributes(outcome: :lands, organization_name: "Carded", lines_up: 'a new production, "Carded"')
    expect(by_contract[runs_two[2]]).to have_attributes(outcome: :chooses, organization_name: "Works and Works Touring")
    expect(by_contract[no_sign_in[2]]).to have_attributes(outcome: :waits)
    expect(ContractConnection.count).to eq(0)
  end

  # Tim, 2026-12-05: "Dan Feltey Productions". The contractor record that
  # the sender reads stays the person's name.
  it "names an organization as told for a contractor, and leaves the contractor record alone" do
    names = { busy[1].id => "Dan Feltey Productions" }
    by_contract = described_class.plan(names: names).index_by(&:contract)
    expect(by_contract[busy[2]]).to have_attributes(outcome: :makes, organization_name: "Dan Feltey Productions")
    expect(by_contract[busy_second]).to have_attributes(outcome: :joins, organization_name: "Dan Feltey Productions")
    expect(by_contract[solo[2]]).to have_attributes(organization_name: "Sophomoric Songs")

    described_class.run!(names: names)
    dans = Organization.find_by!(owner: busy[0])
    expect(dans.name).to eq("Dan Feltey Productions")
    expect(OpenSections.contracts_with(dans)).to contain_exactly(busy[2], busy_second)
    expect(busy[1].reload.name).to eq("Dan Feltey")
    expect(Organization.where(name: "Dan Feltey")).to be_empty
  end

  # Production, 2026-12-06: Dan Feltey's contracts have dates ahead, so
  # becoming the manager of his new organization offered him his other
  # three contracts a moment before the pass connected them.
  it "notifies nobody when a contractor with several contracts has dates ahead" do
    location = create(:location, organization: venue)
    [ busy[2], busy_second ].each_with_index do |contract, i|
      at = (2.weeks.from_now + i.days).change(hour: 20)
      rental = contract.space_rentals.create!(location: location, starts_at: at, ends_at: at + 2.hours, confirmed: true)
      contract.production.shows.create!(date_and_time: at, duration_minutes: 120, location: location, space_rental: rental)
    end
    expect(ContractConnections.dates_ahead?(busy_second)).to be(true)

    result = nil
    expect { result = described_class.run! }.not_to change(Notification, :count)
    expect(result).to have_attributes(failures: [], contracts_connected: 4)
    dans = Organization.find_by!(owner: busy[0])
    expect(OpenSections.contracts_with(dans)).to contain_exactly(busy[2], busy_second)
    expect(busy_second.reload.connect_offered_at).to be_nil
  end

  it "makes one organization per contractor, connects their contracts to it, and notifies nobody" do
    result = nil
    expect { result = described_class.run! }.to change(Organization, :count).by(2).and change(Notification, :count).by(0)

    expect(result).to have_attributes(organizations_made: 2, contracts_connected: 4, failures: [])
    dans = Organization.find_by!(owner: busy[0])
    expect(dans).to have_attributes(name: "Dan Feltey", made_for_contractor?: true)
    expect(dans.productions.pluck(:name)).to contain_exactly("Inevitable", "The Magic Toybox")
    expect(OpenSections.contracts_with(dans)).to contain_exactly(busy[2], busy_second)
    # Someone who runs one organization has the contract connected to it
    # (Tim, 2026-12-06: "There's no choice"); someone who runs several
    # chooses which; someone with no sign-in waits.
    expect(runs_one[2].connections.sole).to have_attributes(status: "connected", linked_organization: Organization.find_by!(name: "Carded"))
    expect(runs_two[2].connections).to be_empty
    expect(no_sign_in[2].connections).to be_empty
  end

  it "makes the people added to a contract viewers of the production its dates are in" do
    added_user = create(:user)
    added = create(:person, user: added_user)
    ContractPerson.create!(contract: solo[2], person: added)

    result = described_class.run!
    production = Organization.find_by!(owner: solo[0]).productions.sole

    expect(result.viewers_added).to eq(1)
    expect(described_class.run!.viewers_added).to eq(0)
    expect(ProductionPermission.find_by!(user: added_user, production: production).role).to eq("viewer")
    expect(production.organization.manageable_by?(added_user)).to be(false)
  end

  it "skips a contractor who is held back, and can be run again without doing anything twice" do
    described_class.run!(hold_back: [ solo[1].id ])
    expect(Organization.where(owner: solo[0])).to be_empty

    expect { described_class.run! }.to change(Organization, :count).by(1)
    expect { described_class.run! }.not_to change(Organization, :count)
    expect(described_class.plan.map(&:outcome).tally).to include(connected: 4, chooses: 1, waits: 1)
  end
end
