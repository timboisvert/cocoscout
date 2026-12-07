# frozen_string_literal: true

require "rails_helper"

# The move of every contractor's mailing list into the contractor's own
# organization (Tim, 2026-12-07: "it's their list, it should be their list on
# their account"). A seller's row is only a box from this release; the pass
# folds each old copy ("From <seller>") into the contractor's main list.
RSpec.describe NewslettersListsMove, landing: false do
  let!(:owner) { create(:user) }
  let!(:venue) { create(:organization, :pro, owner: owner, name: "Stars and Garters") }
  let!(:user) { create(:user) }
  let!(:person) { create(:person, user: user, name: "Thea Example").tap { |p| user.update!(default_person: p) } }
  let!(:contractor) { create(:contractor, organization: venue, person: person, name: "Thea Example") }
  let!(:production) { create(:production, organization: venue, production_type: "third_party", name: "The Holly Problem") }
  let!(:contract) do
    create(:contract, :active, organization: venue, production: production, contractor: contractor,
                               contractor_name: contractor.name, contractor_email: contractor.email)
  end
  # The contractor's own organization, connected to the contract.
  let!(:theirs) do
    create(:organization, owner: user, name: "Thea Presents").tap do |organization|
      create(:organization_role, :manager, user: user, organization: organization)
      ContractConnections.request!(contract: contract, user: user, organization: organization,
                                   production: create(:production, organization: organization, name: "The Holly Problem"))
    end
  end
  let!(:box) { MailingList.create!(organization: venue, kind: "group", name: "Thea's shows", contractor: contractor) }
  # The copy the contractor's organization was kept before this release.
  let!(:copy) { MailingList.create!(organization: theirs, kind: "group", name: "From Stars and Garters", source_list: box) }
  let(:main) { MailingList.main_for!(theirs) }

  # Someone who ticked the box before the release: on the box at the seller's,
  # and copied onto the "From" list at the contractor's.
  def ticked_before!(email, name)
    sellers = Follower.for!(venue, email, name: name)
    box.mailing_list_memberships.insert_all([ { follower_id: sellers.id, created_at: 2.days.ago, updated_at: 2.days.ago } ])
    mine = Follower.for!(theirs, email, name: name)
    copy.mailing_list_memberships.insert_all([ { follower_id: mine.id, created_at: 2.days.ago, updated_at: 2.days.ago } ])
    mine.follower_sources.create!(kind: "shared", mailing_list: copy, occurred_at: 2.days.ago)
    mine
  end

  before { ticked_before!("dana@example.com", "Dana Whitfield") }

  it "says what it would do and writes nothing" do
    boxes = described_class.box_rows
    copies = described_class.copy_rows

    expect(boxes.map { |row| [ row.contractor_name, row.seller.name, row.theirs&.name, row.joined, row.only_this_box, row.was_unshared ] })
      .to eq([ [ "Thea Presents", "Stars and Garters", "Thea Presents", 1, 1, false ] ])
    expect(copies.map { |row| [ row.list.id, row.organization.name, row.seller.name, row.people, row.outcome ] })
      .to eq([ [ copy.id, "Thea Presents", "Stars and Garters", 1, :removed ] ])
    expect(MailingList.exists?(copy.id)).to be(true)
    expect(main.followers).to be_empty
  end

  it "puts a copy's people on the contractor's main list, records the seller's box as where they joined, and removes the copy" do
    result = described_class.run!

    expect(result).to have_attributes(joined_main: 1, removed: 1, archived: 0, kept: 0, fed: 0)
    expect(MailingList.exists?(copy.id)).to be(false)
    expect(main.followers.pluck(:email)).to eq([ "dana@example.com" ])
    dana = theirs.followers.find_by!(email: "dana@example.com")
    expect(dana.follower_sources.pluck(:kind, :mailing_list_id)).to eq([ [ "shared", box.id ] ])
    expect(dana.through_others_only?).to be(true)
    # The seller still holds the tick on its box, and nothing else.
    expect(box.mailing_list_memberships.count).to eq(1)
    expect(venue.followers.following).to be_empty
  end

  it "feeds whoever ticked the box and was never copied, and changes nothing when run again" do
    marcus = Follower.for!(venue, "marcus@example.com", name: "Marcus Oyelaran")
    box.mailing_list_memberships.insert_all([ { follower_id: marcus.id, created_at: 1.day.ago, updated_at: 1.day.ago } ])

    expect(described_class.run!).to have_attributes(joined_main: 1, removed: 1, fed: 1)
    expect(main.followers.pluck(:email)).to contain_exactly("dana@example.com", "marcus@example.com")

    again = described_class.run!
    expect(again).to have_attributes(joined_main: 0, removed: 0, archived: 0, kept: 0, fed: 0, shared_now: 0)
    expect(main.reload.followers.count).to eq(2)
    expect(theirs.followers.count).to eq(2)
  end

  it "archives a copy that a sent email names, so the email's report keeps the name" do
    theirs.follower_emails.create!(subject: "December", status: "sent", sent_at: 1.day.ago, targets: { "list_ids" => [ copy.id ] })

    expect(described_class.copy_rows.sole.outcome).to eq(:archived)
    expect(described_class.run!).to have_attributes(joined_main: 1, removed: 0, archived: 1)
    expect(copy.reload.archived_at).to be_present
    expect(main.followers.pluck(:email)).to eq([ "dana@example.com" ])
  end

  it "keeps a copy that an email still to go names, as an ordinary list nothing feeds" do
    theirs.follower_emails.create!(subject: "January", status: "draft", targets: { "list_ids" => [ copy.id.to_s ] })

    expect(described_class.run!).to have_attributes(joined_main: 1, removed: 0, archived: 0, kept: 1)
    expect(copy.reload).to have_attributes(source_list_id: nil, archived_at: nil)
    expect(copy.followers.pluck(:email)).to eq([ "dana@example.com" ])
    expect(theirs.mailing_lists).to include(copy)
  end

  it "shares a box its seller had kept to itself" do
    box.update_columns(shared_with_contractor: false)

    expect(described_class.box_rows.sole.was_unshared).to be(true)
    expect(described_class.run!.shared_now).to eq(1)
    expect(box.reload.shared_with_contractor).to be(true)
  end
end
