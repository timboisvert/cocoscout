# frozen_string_literal: true

require "rails_helper"

# The mailing list a contract makes (Newsletters, step 1; Tim, 2026-12-06):
# a live contract sold on CocoScout offers its contractor's list at checkout
# by itself, on unless switched off; two switches, words either side can
# change, and notifications for the other side.
RSpec.describe ContractMailingLists do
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

  def contract!(answer: "cocoscout", status: :draft, **attrs)
    contract = create(:contract, status, organization: venue, production: production, contractor: contractor,
                                         contractor_name: contractor.name, contractor_email: contractor.email, **attrs)
    answer_tickets(contract, answer, tiers: answer == "cocoscout" ? tiers : [])
  end

  # Takes effect the way activate! leaves it: the status changes and commits.
  def take_effect!(contract)
    contract.update!(status: :active, activated_at: Time.current)
    contract
  end

  def list
    venue.contractor_boxes.find_by(contractor: contractor)
  end

  # The contractor's own organization: a contract that takes effect is
  # connected to one, made for the contractor if they run none (ContractLanding).
  def their_organization(contract)
    ContractConnection.connected.find_by!(contract: contract).linked_organization
  end

  def notices(to, kind = nil)
    scope = to.notifications.where(category: "followers")
    kind ? scope.where(kind: kind) : scope
  end

  describe "a contract taking effect" do
    it "makes the contractor's list, puts its box on the production's checkout, and names the contractor" do
      expect(list).to be_nil
      take_effect!(contract!)

      expect(list).to have_attributes(name: "Thea Example", kind: "group", shared_with_contractor: true, contractor_offers: true)
      boxes = MailingList.for_checkout(production)
      expect(boxes.map(&:box_words)).to eq([ "Send me news from Stars & Garters", "Send me news about upcoming Thea Example shows" ])
    end

    it "makes nothing while the contract is a draft" do
      contract!
      expect(list).to be_nil
    end

    it "uses the list the organization already keeps for the contractor, with its words" do
      kept = MailingList.create!(organization: venue, kind: "group", name: "Thea's shows", contractor: contractor, checkout_words: "Send me news about Thea's shows")
      take_effect!(contract!)

      expect(venue.contractor_boxes.where(contractor: contractor).to_a).to eq([ kept ])
      expect(MailingList.for_checkout(production).last.box_words).to eq("Send me news about Thea's shows")
    end

    it "names the contractor's own organization once a contract is connected to it" do
      contract = take_effect!(contract!)
      their_organization(contract).update!(name: "The Holly Problem Company")

      expect(MailingList.find(list.id).box_words).to eq("Send me news about upcoming The Holly Problem Company shows")
    end

    it "makes no list with the switch off, when tickets are sold somewhere else, or when the organization archived its list" do
      take_effect!(contract!(offers_mailing_list: false))
      expect(list).to be_nil
      expect(described_class.left_alone_because(Contract.last)).to eq("The switch is off on the contract.")

      elsewhere = take_effect!(contract!(answer: "elsewhere"))
      expect(list).to be_nil
      expect(described_class.left_alone_because(elsewhere)).to match(/aren't sold on CocoScout/)

      MailingList.create!(organization: venue, kind: "group", name: "Thea, before", contractor: contractor, archived_at: 1.day.ago)
      archived = take_effect!(contract!)
      expect(venue.mailing_lists.active.where(contractor: contractor)).to be_empty
      expect(described_class.left_alone_because(archived)).to eq("Stars & Garters archived its list for Thea Example.")
    end

    it "makes the list when the switch is turned on later, with no amendment" do
      contract = take_effect!(contract!(offers_mailing_list: false))
      contract.update!(offers_mailing_list: true)

      expect(list).to be_present
      expect(MailingList.for_checkout(production)).to include(list)
    end
  end

  describe "the two switches" do
    let!(:contract) { take_effect!(contract!) }

    it "takes the box off the checkout when the contractor switches off, removes nobody, and notifies the seller" do
      follower = Follower.for!(venue, "pat@example.com", name: "Pat")
      list.mailing_list_memberships.create!(follower: follower)

      described_class.set_contractor_offers!(list, false)

      expect(MailingList.for_checkout(production)).not_to include(list)
      expect(MailingList.contract_lists(production)).to include(list)
      expect(list.offered_on?(production)).to be(false)
      expect(list.followers).to include(follower)
      expect(notices(owner, "mailing_list_contractor_off").pluck(:title))
        .to eq([ "Thea Example stopped offering its mailing list at your checkout. Nothing else changed." ])

      described_class.set_contractor_offers!(list, true)
      expect(MailingList.for_checkout(production)).to include(list)
      expect(notices(owner, "mailing_list_contractor_on").count).to eq(1)
    end

    it "takes the box off one production when the seller switches off there, and notifies the contractor's side" do
      other = create(:production, organization: venue, production_type: "third_party", name: "Holly After Dark")
      second = create(:contract, :draft, organization: venue, production: other, contractor: contractor, contractor_name: contractor.name)
      take_effect!(answer_tickets(second, "cocoscout", tiers: tiers))

      described_class.set_offered!(list, production, false)

      expect(contract.reload.offers_mailing_list).to be(false)
      expect(MailingList.for_checkout(production)).not_to include(list)
      expect(MailingList.for_checkout(other)).to include(list)
      expect(notices(user, "mailing_list_seller_off").pluck(:title))
        .to eq([ "Stars & Garters stopped offering your mailing list at its checkout for The Holly Problem. Your followers stay." ])

      described_class.set_offered!(list, production, true)
      expect(MailingList.for_checkout(production)).to include(list)
      expect(notices(user, "mailing_list_seller_on").count).to eq(1)
    end
  end

  # The switch on the page of boxes in Newsletters settings (Tim, 2026-12-07).
  describe "the seller's one switch for a contractor" do
    it "switches every live contract with that contractor, and notifies the contractor's side once, naming the productions" do
      take_effect!(contract!)
      other = create(:production, organization: venue, production_type: "third_party", name: "A Second Show")
      second = create(:contract, :draft, organization: venue, production: other, contractor: contractor,
                                         contractor_name: contractor.name, contractor_email: contractor.email)
      take_effect!(answer_tickets(second, "cocoscout", tiers: tiers))

      described_class.set_offered_everywhere!(list, false)
      expect(Contract.where(contractor: contractor).pluck(:offers_mailing_list)).to eq([ false, false ])
      expect(MailingList.for_checkout(production) + MailingList.for_checkout(other)).not_to include(list)
      expect(notices(user, "mailing_list_seller_off").pluck(:title))
        .to eq([ "Stars & Garters stopped offering your mailing list at its checkout for A Second Show and The Holly Problem. Your followers stay." ])

      # Already off: nothing more is said.
      described_class.set_offered_everywhere!(list, false)
      expect(notices(user, "mailing_list_seller_off").count).to eq(1)

      described_class.set_offered_everywhere!(list, true)
      expect(Contract.where(contractor: contractor).pluck(:offers_mailing_list)).to eq([ true, true ])
      expect(notices(user, "mailing_list_seller_on").count).to eq(1)
    end
  end

  describe "telling the contractor's side the box is on" do
    it "notifies the contractor once, on My, when no organization is connected" do
      # Someone who runs several organizations chooses where a contract goes; until then it is connected to none.
      allow(ContractLanding).to receive(:arrive!).and_return(true)
      contract = take_effect!(contract!)

      expect(notices(user, "mailing_list_offered").pluck(:title, :path))
        .to eq([ [ "Stars & Garters now offers your mailing list when it sells your tickets.", "/my/followers" ] ])

      described_class.ensure!(contract)
      expect(notices(user, "mailing_list_offered").count).to eq(1)
    end

    it "waits while the seller's checkout shows no boxes, and says it once they are switched on" do
      TicketingProfile.for(venue).update!(follow_at_checkout: false)
      take_effect!(contract!)
      expect(list).to be_present
      expect(notices(user)).to be_empty

      TicketingProfile.for(venue).update!(follow_at_checkout: true)
      described_class.announce_waiting!(venue)
      expect(notices(user, "mailing_list_offered").count).to eq(1)
    end

    it "notifies the owners and managers of the contractor's organization, inside it" do
      contract = take_effect!(contract!(offers_mailing_list: false))
      theirs = their_organization(contract)
      expect(notices(user)).to be_empty
      contract.update!(offers_mailing_list: true)

      notice = notices(user, "mailing_list_offered").sole
      expect(notice).to have_attributes(organization_id: theirs.id, path: "/manage/newsletters/followers")
    end
  end

  describe "the words" do
    let!(:contract) { take_effect!(contract!) }

    it "lets the seller change them, says who and when, and notifies the contractor's side" do
      described_class.change_words!(list, "  News and new dates from Thea  ", by: owner, organization: venue)

      expect(list.reload).to have_attributes(checkout_words: "News and new dates from Thea", words_changed_by: owner, words_changed_by_organization: venue)
      expect(list.words_changed_at).to be_within(5.seconds).of(Time.current)
      expect(notices(user, "mailing_list_words_changed").pluck(:title))
        .to eq([ %(Stars & Garters changed the text on Thea Example's box at Stars & Garters' checkout. It now says "News and new dates from Thea".) ])
    end

    it "lets the contractor's organization change them, and notifies the seller" do
      theirs = their_organization(contract)
      described_class.change_words!(list, "New dates first", by: user, organization: theirs)

      expect(list.reload.words_changed_by_organization).to eq(theirs)
      expect(notices(owner, "mailing_list_words_changed").count).to eq(1)
      expect(notices(user, "mailing_list_words_changed")).to be_empty
    end

    it "goes back to the usual words when left blank, and says nothing when nothing changed" do
      described_class.change_words!(list, "Other words", by: owner, organization: venue)
      described_class.change_words!(list, "", by: owner, organization: venue)
      expect(list.reload.checkout_words).to be_nil
      expect(list.box_words).to eq("Send me news about upcoming Thea Example shows")

      expect { described_class.change_words!(list, "Send me news about upcoming Thea Example shows", by: owner, organization: venue) }
        .not_to(change { notices(user).count })
    end

    it "refuses more than 80 characters, and a link" do
      expect(described_class.words_problem("x" * 81)).to eq("Keep the text to 80 characters or fewer.")
      expect(described_class.words_problem("See www.example.com")).to eq("The text can't hold a link.")
      expect(described_class.words_problem("News from Thea")).to be_nil
      expect { described_class.change_words!(list, "Visit https://example.com", by: owner, organization: venue) }
        .to raise_error(ActiveRecord::RecordInvalid)
    end
  end

  describe "followers reached" do
    let!(:contract) { take_effect!(contract!) }

    def join!(count)
      count.times do
        follower = Follower.for!(venue, "buyer#{@joined = @joined.to_i + 1}@example.com")
        list.mailing_list_memberships.create!(follower: follower)
      end
    end

    it "notifies the contractor's side at the first follower and at each milestone, once each" do
      join!(1)
      expect(notices(user, "mailing_list_first_follower").pluck(:title)).to eq([ "Thea Example has a first follower through Stars & Garters." ])

      join!(23)
      expect(notices(user, "mailing_list_milestone")).to be_empty
      join!(1)
      expect(notices(user, "mailing_list_milestone").pluck(:title)).to eq([ "25 people follow Thea Example through Stars & Garters. An email to them about your next date uses 25 of your email credits." ])

      join!(3)
      expect(notices(user, "mailing_list_first_follower").count).to eq(1)
      expect(notices(user, "mailing_list_milestone").count).to eq(1)
      expect(list.reload.milestone_notified).to eq(25)
    end

    it "says nothing about a milestone a list had already passed" do
      list.update_columns(milestone_notified: described_class.milestone_reached(2))
      join!(3)
      expect(notices(user, "mailing_list_first_follower")).to be_empty
    end
  end
end
