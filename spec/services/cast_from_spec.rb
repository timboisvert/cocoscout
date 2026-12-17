# frozen_string_literal: true

require "rails_helper"

# Who a production casts from, and the pools that fill themselves (1.5.2).
RSpec.describe CastFrom do
  let(:org) { create(:organization, :pro) }
  let(:family_show) { create(:production, organization: org, name: "Bright Star Circus") }
  let(:cabaret) { create(:production, organization: org, name: "Cabaret") }
  let(:labels) { CastingLabels.new(org) }

  def person(name) = create(:person, name: name).tap { |p| org.people << p }
  def cast_from(production) = Person.where(id: CastFrom.person_ids([ production.id ])).order(:name).pluck(:name)

  def pool(name, **attributes) = create(:talent_pool, production: nil, organization: org, name: name, **attributes)

  it "adds a production's own pool and the pools it uses, each person once" do
    ana, ben, cat = %w[Ana Ben Cat].map { |name| person(name) }
    family_show.talent_pool.add!(ana)
    company = pool("Saturday company")
    company.keep_for!([ family_show, cabaret ])
    [ ana, ben ].each { |p| company.add!(p) }
    pool("Nobody uses this", any_production: true).add!(cat)

    expect(cast_from(family_show)).to eq(%w[Ana Ben])
    expect(cast_from(cabaret)).to eq(%w[Ana Ben])
    expect(CastFrom.pairs(production_ids: [ family_show.id ]).size).to eq(2)
    expect(CastFrom.production_ids([ ben.id ])).to contain_exactly(family_show.id, cabaret.id)
    expect(CastFrom.pairs(person_ids: [])).to eq([])
  end

  it "keeps to people good for everything a production needs, its own pool aside" do
    ana, ben, own = %w[Ana Ben Own].map { |name| person(name) }
    family_show.talent_pool.add!(own)
    comedians = pool("Comedians")
    comedians.keep_for!([ family_show, cabaret ])
    [ ana, ben ].each { |p| comedians.add!(p) }
    labels.set!(ana, good_for: [ "Family shows", "Corporate events" ])
    labels.set!(ben, good_for: [ "Family shows" ])

    family_show.good_for_labels = org.casting_labels.good_for.where(name: [ "Family shows", "Corporate events" ])

    expect(cast_from(family_show)).to eq(%w[Ana Own])
    expect(cast_from(cabaret)).to eq(%w[Ana Ben])
  end

  it "never includes someone left out of the production, and leaves the others alone" do
    ana = person("Ana")
    company = pool("Company")
    company.keep_for!([ family_show, cabaret ])
    company.add!(ana)
    family_show.production_left_outs.create!(person: ana)

    expect(cast_from(family_show)).to eq([])
    expect(cast_from(cabaret)).to eq([ "Ana" ])
    expect(family_show.casts_from?([ ana.id ])).to be(false)
  end

  it "wants someone who is put in a production's own pool after being left out of it" do
    ana = person("Ana")
    family_show.production_left_outs.create!(person: ana)
    family_show.talent_pool.add!(ana)

    expect(cast_from(family_show)).to eq([ "Ana" ])
  end

  describe "a pool that fills itself" do
    let(:comedians) do
      pool("Family-friendly comedians", fills_itself: true).tap do |made|
        made.casting_labels = CastingLabel.named(org, "does", %w[Stand-up Improv]).to_a + CastingLabel.named(org, "good_for", [ "Family shows" ]).to_a
        TalentPoolFill.new(made).call
      end
    end

    it "holds everyone who does any of it and is good for all of it, as their labels change" do
      ana, ben, cat = %w[Ana Ben Cat].map { |name| person(name) }
      comedians
      labels.set!(ana, does: [ "Stand-up" ], good_for: [ "Family shows" ])
      labels.set!(ben, does: [ "Improv" ], good_for: [ "Comedy nights" ])
      labels.set!(cat, does: [ "Dance" ], good_for: [ "Family shows" ])
      expect(comedians.people).to contain_exactly(ana)

      labels.add!([ ben, cat ], does: [ "Stand-up" ], good_for: [ "Family shows" ])
      expect(comedians.people.reload).to contain_exactly(ana, ben, cat)

      labels.set!(ana, good_for: [])
      expect(comedians.people.reload).to contain_exactly(ben, cat)
    end

    it "keeps out someone taken out of it until they're put back" do
      ana = person("Ana")
      labels.set!(ana, does: [ "Stand-up" ], good_for: [ "Family shows" ])
      comedians.remove!(ana)
      labels.add!([ ana ], does: [ "Improv" ])
      expect(comedians.people.reload).to be_empty

      comedians.add!(ana)
      expect(comedians.people.reload).to contain_exactly(ana)
    end

    it "only ever holds people in the organization's Contacts" do
      outsider = create(:person, name: "Outsider")
      comedians
      labels.set!(outsider, does: [ "Stand-up" ], good_for: [ "Family shows" ])

      expect(comedians.people.reload).to be_empty
    end
  end
end
