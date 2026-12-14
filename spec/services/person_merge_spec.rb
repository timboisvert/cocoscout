# frozen_string_literal: true

require "rails_helper"

# Superadmin's merge of one person into another. It used to move about
# fourteen kinds of record and then delete the person, which deleted their
# pay and tax forms with them, and it raised whenever the person merged away
# had an account and the one kept had none.
RSpec.describe PersonMerge do
  let(:organization) { create(:organization) }
  let(:source) { create(:person, name: "Dana Morris") }
  let(:target) { create(:person, name: "Dana M. Morris") }

  def merge
    described_class.new(source, into: target).call
  end

  describe "what the merged-away person did" do
    it "moves to the person kept" do
      show = create(:show)
      availability = create(:show_availability, :available, available_entity: source, show: show)
      message = create(:message_recipient, recipient: source)
      email = create(:email_log, recipient_entity: source)
      source.organizations << organization

      merge

      expect(availability.reload.available_entity).to eq(target)
      expect(message.reload.recipient).to eq(target)
      expect(email.reload.recipient_entity).to eq(target)
      expect(target.reload.organizations).to include(organization)
      expect(Person.exists?(source.id)).to be(false)
    end

    it "keeps the kept person's own answer where both answered" do
      show = create(:show)
      other_show = create(:show)
      create(:show_availability, :available, available_entity: source, show: show)
      create(:show_availability, :available, available_entity: source, show: other_show)
      kept = create(:show_availability, :unavailable, available_entity: target, show: show)

      merge

      answers = ShowAvailability.where(available_entity: target)
      expect(answers.where(show: show).to_a).to eq([ kept ])
      expect(kept.reload.status).to eq("unavailable")
      expect(answers.where(show: other_show).count).to eq(1)
      expect(ShowAvailability.where(available_entity_type: "Person", available_entity_id: source.id)).to be_empty
    end

    it "deletes the merged-away person's own profile with them" do
      create(:profile_headshot, :with_image, profileable: source)

      merge

      expect(ProfileHeadshot.where(profileable_type: "Person", profileable_id: source.id)).to be_empty
      expect(Person.exists?(source.id)).to be(false)
    end
  end

  describe "what a merge can't move" do
    it "refuses, and changes nothing, when the merged-away person has a tax form" do
      form = create(:w9_submission, organization: organization, person: source)
      availability = create(:show_availability, :available, available_entity: source)

      expect { merge }.to raise_error(PersonMerge::Refused, /Dana Morris has records a merge can't move.*1 w9 submission\. Nothing was changed\./)

      expect(Person.exists?(source.id)).to be(true)
      expect(form.reload.person).to eq(source)
      expect(availability.reload.available_entity).to eq(source)
    end

    it "looks at every column that names a person, so a new one is never deleted from silently" do
      columns = described_class.person_columns

      expect(columns).to include([ "w9_submissions", "person_id", nil ], [ "payout_ledger_entries", "payee_id", "payee_type" ],
                                 [ "shift_vacancies", "filled_by_id", nil ], [ "users", "default_person_id", nil ])
      expect(columns.map(&:first)).not_to include("people")
    end

    it "moves only tables and columns that exist" do
      connection = ActiveRecord::Base.connection

      described_class::MOVES.each do |table, id_column, type_column|
        names = connection.columns(table).map(&:name)
        expect(names).to include("id", id_column), "#{table} has no #{id_column}"
        expect(names).to include(type_column), "#{table} has no #{type_column}" if type_column
      end
    end
  end

  describe "the account" do
    it "goes to the kept person when only the merged-away person had one" do
      account = create(:user)
      source.update!(user: account)
      account.update!(default_person: source)

      merge

      expect(target.reload.user).to eq(account)
      expect(account.reload.default_person).to eq(target)
      expect(account.people.to_a).to eq([ target ])
    end

    it "stays, with the kept profile its default, when both are profiles of one account" do
      account = create(:user)
      source.update!(user: account)
      target.update!(user: account)
      account.update!(default_person: source)

      merge

      expect(account.reload.default_person).to eq(target)
      expect(account.people.to_a).to eq([ target ])
    end

    it "refuses when each has their own account" do
      source.update!(user: create(:user, email_address: "dana@example.com"))
      target.update!(user: create(:user, email_address: "dana.morris@example.com"))

      expect { merge }.to raise_error(PersonMerge::Refused, /each have their own account \(dana@example.com and dana.morris@example.com\)/)

      expect(Person.exists?(source.id)).to be(true)
      expect(source.reload.user.email_address).to eq("dana@example.com")
    end
  end

  it "refuses to merge a person into themselves" do
    expect { described_class.new(source, into: source).call }.to raise_error(PersonMerge::Refused)
    expect(Person.exists?(source.id)).to be(true)
  end
end
