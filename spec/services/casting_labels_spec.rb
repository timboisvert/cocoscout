# frozen_string_literal: true

require "rails_helper"

RSpec.describe CastingLabels do
  let(:org) { create(:organization) }
  let(:person) { create(:person).tap { |p| org.people << p } }
  let(:labels) { described_class.new(org) }

  def does(someone = person) = labels.names_by_person([ someone.id ], "does")[someone.id]

  it "writes down the starter lists the first time one is used, and leaves out names on neither" do
    expect(CastingLabel.choices(org, "does")).to include("Stand-up")
    expect(org.casting_labels).to be_empty

    labels.set!(person, does: [ "stand-up", "Juggling knives" ])

    expect(does).to eq([ "Stand-up" ])
    expect(org.casting_labels.does.count).to eq(CastingLabel::STARTERS["does"].size)
  end

  it "replaces one list and leaves the other as it is" do
    labels.set!(person, does: %w[Dance Host], good_for: [ "Family shows" ])
    labels.set!(person, does: [ "Host" ])

    expect(does).to eq([ "Host" ])
    expect(labels.names_by_person([ person.id ], "good_for")[person.id]).to eq([ "Family shows" ])
  end

  it "belongs to one organization: another's list says nothing about the same person" do
    labels.set!(person, does: [ "Host" ])

    expect(described_class.new(create(:organization)).names_by_person([ person.id ], "does")).to eq({})
  end

  it "suggests what their roles here say, and sets nothing on its own" do
    production = create(:production, organization: org)
    role = create(:role, production: production, name: "Host")
    create(:show_person_role_assignment, show: create(:show, production: production), role: role, assignable: person)

    expect(labels.suggested_does(person)).to eq([ "Host" ])
    expect(does).to be_nil

    labels.set!(person, does: [ "Host" ])
    expect(labels.suggested_does(person)).to eq([])
  end

  it "renames, adds, and removes entries on the lists, for everyone who had them" do
    labels.set!(person, does: %w[Dance Host])
    dance, host = org.casting_labels.does.where(name: %w[Dance Host]).order(:name)

    labels.rewrite_lists!(remove: [ dance.id ], names: { host.id => "Emcee" }, new_names: { "does" => [ "Juggling", "" ] })

    expect(does).to eq([ "Emcee" ])
    expect(org.casting_labels.does.pluck(:name)).to include("Juggling")
  end
end
