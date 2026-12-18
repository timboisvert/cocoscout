# frozen_string_literal: true

require "rails_helper"

# The changeover to 1.5.2's pools: every production goes on casting from
# exactly the people it did before.
RSpec.describe TalentPoolConversion do
  let(:org) { create(:organization, :pro) }
  let(:alpha) { create(:production, organization: org, name: "Alpha") }
  let(:bravo) { create(:production, organization: org, name: "Bravo") }
  let(:ana) { create(:person, name: "Ana") }
  let(:ben) { create(:person, name: "Ben") }

  def put(person, production) = production.talent_pool.talent_pool_memberships.create!(member: person)
  def cast_from(production) = Person.where(id: CastFrom.person_ids([ production.id ])).order(:name).pluck(:name)

  it "leaves a pool only its own production used as that production's own" do
    put(ana, alpha)
    put(ben, bravo)

    described_class.call

    expect(cast_from(alpha)).to eq([ "Ana" ])
    expect(cast_from(bravo)).to eq([ "Ben" ])
    expect(alpha.reload.talent_pool).to be_own
  end

  it "makes a pool several productions shared the organization's, for exactly them, and sets the unused one aside" do
    put(ana, alpha)
    put(ben, bravo)
    stale = bravo.talent_pool
    TalentPoolShare.create!(talent_pool: alpha.talent_pool, production: bravo)
    shared = alpha.talent_pool

    described_class.call

    expect(shared.reload).to have_attributes(production_id: nil, name: "Alpha and Bravo", any_production: false)
    expect(shared.chosen_productions).to contain_exactly(alpha, bravo)
    expect(cast_from(alpha)).to eq([ "Ana" ])
    expect(cast_from(bravo)).to eq([ "Ana" ])
    expect(stale.reload.set_aside_at).to be_present
    expect(stale.people).to contain_exactly(ben)
  end

  it "makes an organization's single pool one any production can use, and new productions start with" do
    put(ana, alpha)
    bravo
    single = alpha.talent_pool
    # The app no longer reads these two columns; the changeover does.
    Organization.connection.execute("UPDATE organizations SET talent_pool_mode = 'single', organization_talent_pool_id = #{single.id} WHERE id = #{org.id}")

    described_class.call

    expect(single.reload).to have_attributes(production_id: nil, any_production: true, starts_new_productions: true)
    expect(cast_from(alpha)).to eq([ "Ana" ])
    expect(cast_from(bravo)).to eq([ "Ana" ])
    expect(create(:production, organization: org).used_pools).to include(single)
  end
end
