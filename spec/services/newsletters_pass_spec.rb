# frozen_string_literal: true

require "rails_helper"

# The pass for contracts that were live before a contract made its own
# mailing list and ticket page (NewslettersPass; Tim, 2026-12-06: one
# notification to each contractor's organization, and past buyers are never
# added).
RSpec.describe NewslettersPass do
  let!(:owner) { create(:user) }
  let!(:venue) { create(:organization, :pro, owner: owner, name: "Stars & Garters") }
  let!(:user) { create(:user) }
  let!(:person) { create(:person, user: user, name: "Thea Example").tap { |p| user.update!(default_person: p) } }
  let!(:contractor) { create(:contractor, organization: venue, person: person, name: "Thea Example") }
  let!(:production) { create(:production, organization: venue, production_type: "third_party", name: "The Holly Problem") }
  let(:tiers) { [ { "name" => "General", "price" => "20", "quantity" => "60" } ] }

  before do
    enable_ticketing(venue)
    FollowerTemplates.ensure!
  end

  # A contract as it stood before any of this: live, connected to the
  # contractor's organization, with no list, no ticket page, and no notices.
  def old_contract!(answer: "cocoscout")
    contract = create(:contract, :draft, organization: venue, production: production, contractor: contractor,
                                         contractor_name: contractor.name, contractor_email: contractor.email)
    answer_tickets(contract, answer, tiers: answer == "cocoscout" ? tiers : [])
    contract.update!(status: :active, activated_at: Time.current)
    theirs = ContractConnection.connected.find_by!(contract: contract).linked_organization
    venue.mailing_lists.where(contractor: contractor).destroy_all
    TicketingProfile.where(organization: theirs).destroy_all
    Notification.where(user: user).delete_all
    [ contract, theirs.reload ]
  end

  it "plans without writing, then makes the list and the page, and notifies each contractor's organization once" do
    contract, theirs = old_contract!

    row = described_class.plan.sole
    expect(row).to have_attributes(list_words: "Made", left_alone: nil)
    expect(row.box_words).to include("On Stars & Garters's checkout for The Holly Problem").or include("On Stars & Garters' checkout")
    expect(row.page_words).to start_with("Made: cocoscout.com/tickets/")
    expect(venue.mailing_lists.where(contractor: contractor)).to be_empty
    expect(TicketingProfile.where(organization: theirs)).to be_empty

    result = described_class.run!
    expect(result).to have_attributes(lists_made: 1, pages_made: 1, failures: [])
    list = venue.mailing_lists.find_by!(contractor: contractor)
    expect(MailingList.for_checkout(production)).to include(list)
    expect(list.box_notified_at).to be_present
    profile = TicketingProfile.find_by!(organization: theirs)

    notices = user.notifications.where(category: "followers")
    expect(notices.pluck(:kind)).to eq([ "ticket_page_ready" ])
    expect(notices.sole.title).to eq("#{theirs.name} now has a ticket page, cocoscout.com/tickets/#{profile.slug}, with every date you have under contract. " \
                                      "Stars & Garters offers your mailing list at checkout when it sells your tickets.")

    # Again: nothing new is made, and nothing is said that was already said about the box.
    again = described_class.run!
    expect(again).to have_attributes(lists_made: 0, pages_made: 0)
    expect(contract.reload.offers_mailing_list).to be(true)
  end

  it "keeps a list that exists, marks the milestone it stands at, and adds no past buyers" do
    _contract, theirs = old_contract!
    kept = venue.mailing_lists.create!(kind: "group", name: "Thea's shows", contractor: contractor, shared_with_contractor: true)
    3.times { |n| kept.mailing_list_memberships.create!(follower: Follower.for!(venue, "fan#{n}@example.com")) }
    kept.update_columns(milestone_notified: 0)
    Notification.where(user: user).delete_all
    # A past buyer who never ticked a box naming the contractor.
    Follower.for!(venue, "buyer@example.com", consented: false)

    expect(described_class.plan.sole.list_words).to eq('Kept: "Thea\'s shows", 3 followers')
    result = described_class.run!

    expect(venue.mailing_lists.where(contractor: contractor).to_a).to eq([ kept ])
    expect(kept.reload.milestone_notified).to eq(1)
    expect(kept.followers.count).to eq(3)
    expect(result.followers_kept).to eq(3)
    expect(theirs.followers.pluck(:email)).to match_array(%w[fan0@example.com fan1@example.com fan2@example.com])
    expect(user.notifications.where(kind: "mailing_list_first_follower")).to be_empty
  end

  it "makes no list for tickets sold somewhere else, says why, and still makes the page" do
    _contract, theirs = old_contract!(answer: "elsewhere")

    row = described_class.plan.sole
    expect(row.left_alone).to match(/aren't sold on CocoScout/)
    expect(row).to have_attributes(list_words: "None", box_words: "Not on a checkout")

    described_class.run!
    expect(venue.mailing_lists.where(contractor: contractor)).to be_empty
    expect(TicketingProfile.find_by(organization: theirs)).to be_present
    title = user.notifications.where(kind: "ticket_page_ready").sole.title
    expect(title).to end_with("with every date you have under contract.")
  end
end
