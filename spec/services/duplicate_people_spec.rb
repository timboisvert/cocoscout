# frozen_string_literal: true

require "rails_helper"

# Superadmin's duplicate person finder: people who share an email address, a
# phone number, or a name come out as one group that says why.
RSpec.describe DuplicatePeople do
  def groups
    described_class.new.groups
  end

  it "groups people with the same email address, whatever its case" do
    first = create(:person, name: "Dana Morris", email: "dana@example.com")
    second = create(:person, name: "D. Morris", email: "dana2@example.com")
    second.update_column(:email, " Dana@Example.com")
    create(:person, name: "Someone Else", email: "else@example.com")

    expect(groups.size).to eq(1)
    expect(groups.first.people).to contain_exactly(first, second)
    expect(groups.first.reasons).to eq([ :email ])
    expect(groups.first).to be_sure
  end

  it "groups people with the same phone number, however it is written" do
    first = create(:person, name: "Rosa Delgado", email: "rosa@example.com", phone: "(312) 555-0142")
    second = create(:person, name: "Rosa D.", email: "rosa.d@example.com", phone: "+1 312.555.0142")

    expect(groups.first.people).to contain_exactly(first, second)
    expect(groups.first.reasons).to eq([ :phone ])
  end

  it "groups people with the same name as a maybe" do
    first = create(:person, name: "Tom Kwan", email: "tom@example.com")
    second = create(:person, name: "tom  kwan", email: "tkwan@example.com")

    expect(groups.first.people).to contain_exactly(first, second)
    expect(groups.first.reasons).to eq([ :name ])
    expect(groups.first).not_to be_sure
  end

  it "puts three records of one person in one group, with every reason" do
    first = create(:person, name: "Sam Okafor", email: "sam@example.com")
    second = create(:person, name: "Sam Okafor", email: "sam.o@example.com", phone: "312-555-0199")
    third = create(:person, name: "Samuel O.", email: "samuel@example.com", phone: "3125550199")

    expect(groups.size).to eq(1)
    expect(groups.first.people).to contain_exactly(first, second, third)
    expect(groups.first.reasons).to eq(%i[phone name])
  end

  it "lists the surest groups first, and a person with an account first in their group" do
    create(:person, name: "Ana Lima", email: "ana1@example.com")
    create(:person, name: "Ana Lima", email: "ana2@example.com")
    without_account = create(:person, name: "Bo Chen", email: "bo@example.com")
    with_account = create(:person, name: "Bo C.", email: "bo@example.com", user: create(:user))

    expect(groups.map(&:reasons)).to eq([ [ :email ], [ :name ] ])
    expect(groups.first.people).to eq([ with_account, without_account ])
  end

  it "finds nothing when nobody shares anything" do
    create(:person, name: "One Person", email: "one@example.com")
    create(:person, name: "Another Person", email: "another@example.com")

    expect(groups).to be_empty
  end
end
