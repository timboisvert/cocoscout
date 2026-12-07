# frozen_string_literal: true

require "rails_helper"

# Followers through the contract (Tim, 2026-11-17): a mailing list for a
# contractor's shows, collected on the selling organization's checkout and
# shared with everyone on the contract. On My when the contract isn't
# connected to an organization of their own; in that organization once it
# is: read-only on the free plan, its own followers on Pro.
RSpec.describe "Followers shared through a contract", type: :request, landing: false do
  include ActiveJob::TestHelper

  let(:password) { "Password123!" }
  # The organization that sells the tickets and keeps the list.
  let!(:owner) { create(:user, password: password) }
  let!(:owner_person) { create(:person, user: owner).tap { |p| owner.update!(default_person: p) } }
  let!(:venue) { create(:organization, :pro, owner: owner, name: "Stars and Garters") }
  # The contractor, and someone else on the contract.
  let!(:user) { create(:user, password: password) }
  let!(:person) { create(:person, user: user, name: "Thea Example").tap { |p| user.update!(default_person: p) } }
  let!(:contractor) { create(:contractor, organization: venue, person: person, name: "Thea Example") }
  let!(:production) { create(:production, organization: venue, production_type: "third_party", name: "The Holly Problem") }
  let!(:contract) do
    create(:contract, :active, organization: venue, production: production, contractor: contractor,
                               contractor_name: contractor.name, contractor_email: contractor.email)
  end
  let!(:list) { venue.mailing_lists.create!(kind: "group", name: "Thea's shows", contractor: contractor) }

  before { create(:organization_role, :manager, user: owner, organization: venue) }

  def sign_in(who)
    post handle_signin_path, params: { email_address: who.email_address, password: password }
  end

  def follow!(email, name, mailing_list: list)
    follower = Follower.for!(mailing_list.organization, email, name: name)
    mailing_list.mailing_list_memberships.create!(follower: follower)
    follower.follower_sources.create!(kind: "manual", mailing_list: mailing_list, occurred_at: Time.current)
    follower
  end

  # The contractor's own organization, connected to the contract.
  def connected_organization!(**traits)
    theirs = create(:organization, owner: user, name: "Thea Presents", **traits)
    create(:organization_role, :manager, user: user, organization: theirs)
    their_production = create(:production, organization: theirs, name: "The Holly Problem")
    connection = ContractConnections.request!(contract: contract, user: user, organization: theirs, production: their_production)
    ContractConnections.accept!(connection, user: owner)
    theirs
  end

  describe "at checkout" do
    it "puts the contractor's box on every production under a live contract, after the main list, saying who can email them" do
      boxes = MailingList.for_checkout(production)

      # The main list comes first, then the production's own (Tim, 2026-11-17).
      expect(boxes.map(&:name)).to eq([ "Stars and Garters", "Thea's shows" ])
      # A contractor's box names the contractor (Tim, 2026-12-06).
      expect(boxes.last.box_words).to eq("Send me news about upcoming Thea Example shows")
      expect(boxes.last.box_note).to eq("Thea Example and Stars and Garters can both email you.")
      expect(boxes.first.box_note).to be_nil
    end

    it "leaves when the contract is no longer live, and isn't on a production the contractor has nothing to do with" do
      other = create(:production, organization: venue, name: "House Show")
      expect(MailingList.for_checkout(other).map(&:name)).to eq([ "Stars and Garters" ])

      contract.update_columns(status: "completed")
      expect(MailingList.for_checkout(production).map(&:name)).to eq([ "Stars and Garters" ])
    end

    it "says nothing about sharing when the organization keeps the list to itself" do
      list.update!(shared_with_contractor: false)
      expect(list.box_note).to be_nil
    end
  end

  describe "on the list's own page" do
    before do
      sign_in(owner)
      post set_organization_path(id: venue.id)
    end

    it "says who the list is for and what it collects from, and can be changed" do
      get manage_mailing_list_path(list)
      doc = Nokogiri::HTML(response.body)
      expect(doc.at_css("[data-list-contractor]").text).to include("Contractor", "Thea Example", "Shared")
      expect(doc.at_css("[data-collects-from]").text).to include("Under contract")
      # Every change is in the Actions box; the cards only tell (Tim, 2026-11-30).
      expect(doc.css("[data-list-contractor] button, [data-collects-from] button")).to be_empty
      expect(response.body).to include("Change the contractor")

      patch manage_mailing_list_contractor_path(list), params: { contractor_id: "", shared_with_contractor: "1" }
      expect(list.reload.contractor).to be_nil

      patch manage_mailing_list_contractor_path(list), params: { contractor_id: contractor.id, shared_with_contractor: "0" }
      expect(list.reload).to have_attributes(contractor_id: contractor.id, shared_with_contractor: false)
    end
  end

  describe "a production's Checkout boxes" do
    let!(:holiday) { venue.mailing_lists.create!(kind: "group", name: "Holiday shows") }

    before do
      TicketingProfile.for(venue).update!(enabled: true)
      sign_in(owner)
      post set_organization_path(id: venue.id)
    end

    it "lists every box with why it's there, and adds or removes one of the other lists" do
      get manage_edit_production_ticketing_path(production, section: "boxes")
      expect(response).to have_http_status(:ok)
      expect(response.body).to include("Boxes on this production").and include("From your contract with Thea Example").and include("On every production")
      expect(response.body).not_to include("Chosen for this production")

      patch manage_update_production_ticketing_path(production, section: "boxes"), params: { mailing_list_ids: [ holiday.id ] }
      expect(MailingList.for_checkout(production).map(&:name)).to eq([ "Stars and Garters", "Thea's shows", "Holiday shows" ])
      follow_redirect!
      expect(response.body).to include("Chosen for this production")

      # The contract's list isn't something to untick here: sending nothing removes only the chosen one.
      patch manage_update_production_ticketing_path(production, section: "boxes"), params: { mailing_list_ids: [ "" ] }
      expect(MailingList.for_checkout(production).map(&:name)).to eq([ "Stars and Garters", "Thea's shows" ])
    end

    # Newsletters, step 1 (Tim, 2026-12-06): the contractor's box has this
    # organization's switch for the production, changed with no amendment.
    it "switches the contractor's box off and on for this production, and keeps its row" do
      boxes = manage_edit_production_ticketing_path(production, section: "boxes")
      get boxes
      doc = Nokogiri::HTML(response.body)
      expect(doc.at_css("[data-box='#{list.id}'] form[action='#{manage_production_ticketing_box_path(production, list)}']")).to be_present
      expect(doc.at_css("[data-box='#{list.id}']").text).to include("Change text")

      patch manage_production_ticketing_box_path(production, list), params: { offered: "0" }
      expect(response).to redirect_to(boxes)
      expect(contract.reload.offers_mailing_list).to be(false)
      expect(MailingList.for_checkout(production)).not_to include(list)
      follow_redirect!
      expect(response.body).to include("no longer offers").and include("Switched off for The Holly Problem")
      expect(Nokogiri::HTML(response.body).at_css("[data-box='#{list.id}']")["data-box-offered"]).to eq("false")

      patch manage_production_ticketing_box_path(production, list), params: { offered: "1" }
      expect(contract.reload.offers_mailing_list).to be(true)
      expect(MailingList.for_checkout(production)).to include(list)
    end

    it "changes the box's words from the window, says who changed them, and shows when the contractor switched its side off" do
      boxes = manage_edit_production_ticketing_path(production, section: "boxes")
      patch manage_mailing_list_words_path(list, return_to: boxes), params: { words: "New dates from Thea" }
      expect(response).to redirect_to(boxes)
      expect(list.reload).to have_attributes(checkout_words: "New dates from Thea", words_changed_by: owner, words_changed_by_organization: venue)
      follow_redirect!
      expect(response.body).to include("The box now says").and include("last changed the text, on")

      patch manage_mailing_list_words_path(list, return_to: boxes), params: { words: "See https://example.com" }
      expect(flash[:alert]).to eq("The text can't hold a link.")
      patch manage_mailing_list_words_path(list, return_to: "https://example.com/elsewhere"), params: { usual: "1", words: "anything" }
      expect(response).to redirect_to(manage_mailing_list_path(list))
      expect(list.reload.checkout_words).to be_nil

      list.update!(contractor_offers: false)
      get boxes
      row = Nokogiri::HTML(response.body).at_css("[data-box='#{list.id}']")
      expect(row.text).to include("Switched off by Thea Example", "can switch it back on")
      expect(row.at_css("form")).to be_nil
    end
  end

  describe "My Followers" do
    before { follow!("dana@example.com", "Dana Whitfield") }

    # Tim, 2026-12-06: "No more downloading the mailing list for contractors. It's only for use on CocoScout."
    it "shows the contractor everyone on the list with the address partly hidden, and nothing to export or download" do
      sign_in(user)
      get my_followers_path

      expect(response).to have_http_status(:ok)
      expect(response.body).to include("My Followers").and include("Dana Whitfield").and include("d••••@example.com")
        .and include("Added by Stars and Garters")
      expect(response.body).not_to include("dana@example.com")
      doc = Nokogiri::HTML(response.body)
      expect(doc.css("[data-shared-list] button").map { |button| button.text.strip }.reject(&:blank?)).to be_empty
      expect(doc.at_css("[data-shared-list]").text).not_to include("Export")
      expect(response.body).not_to include("export a list")

      # The old spreadsheet address no longer answers with one.
      get my_followers_download_path(list)
      expect(response).to redirect_to(my_followers_path)
      expect(flash[:alert]).to eq(SharedFollowers::NO_DOWNLOAD)

      # The search goes by name only: an address can't be found a letter at a time.
      get my_followers_path, params: { q: "dana@" }
      expect(response.body).not_to include("Dana Whitfield")
      get my_followers_path, params: { q: "whit" }
      expect(response.body).to include("Dana Whitfield")
    end

    it "is for everyone on the contract, not only the contractor" do
      colleague = create(:user, password: password)
      ContractPerson.create!(contract: contract, person: create(:person, user: colleague, name: "Robin Colleague"))

      sign_in(colleague)
      get my_followers_path
      expect(response.body).to include("Dana Whitfield")
    end

    it "is in the My menu only for someone a list is shared with, and nobody else can reach it" do
      sign_in(user)
      get my_contracts_path
      expect(response.body).to include(my_followers_path)

      stranger = create(:user, password: password)
      create(:person, user: stranger)
      get signout_path
      sign_in(stranger)
      get my_followers_path
      expect(response).to redirect_to(my_dashboard_path)
      get my_followers_download_path(list)
      expect(response).to redirect_to(my_followers_path)
    end

    it "leaves out someone who stopped following, and closes when sharing is switched off" do
      Follower.find_by!(email: "dana@example.com").update!(status: "unsubscribed")
      follow!("marcus@example.com", "Marcus Oyelaran")
      sign_in(user)

      get my_followers_path
      expect(response.body).to include("Marcus Oyelaran")
      expect(response.body).not_to include("Dana Whitfield")

      list.update!(shared_with_contractor: false)
      get my_followers_path
      expect(response).to redirect_to(my_dashboard_path)
    end

    it "keeps the followers after the contract ends" do
      contract.update_columns(status: "completed")
      sign_in(user)
      get my_followers_path

      expect(response.body).to include("Dana Whitfield")
    end
  end

  describe "in a connected organization on the free plan" do
    let!(:theirs) { connected_organization! }

    before do
      # The seller's checkout shows mailing list boxes: its box office is
      # enabled, and it sells a date of the show.
      TicketingProfile.for(venue).update!(enabled: true)
      create(:ticket_listing, organization: venue, production: production, show: create(:show, production: production), status: "on_sale")
      follow!("dana@example.com", "Dana Whitfield")
      sign_in(user)
      post set_organization_path(id: theirs.id)
    end

    it "opens the whole section, with a card to each seller's box, the followers with hidden addresses, and no download" do
      get manage_mailing_lists_path
      expect(response).to have_http_status(:ok)
      get manage_newsletter_followers_path
      expect(response).to have_http_status(:ok)
      card = Nokogiri::HTML(response.body).at_css("[data-from-others]")
      expect(card.text.squish).to include("From ticket sales", "Stars and Garters offers your mailing list at its checkout.")
      expect(card.at_css("a[href='#{manage_shared_followers_path}']").text).to eq("See your box")

      get manage_shared_followers_path

      doc = Nokogiri::HTML(response.body)
      expect(doc.at_css("title").text).to eq("Newsletters")
      row = doc.at_css("[data-seller-list='#{list.id}']")
      expect(row.text).to include("Stars and Garters", "for The Holly Problem", "1 follower", "Send me news about upcoming Thea Presents shows",
                                  "Thea Presents and Stars and Garters can both email you.", "Change text")
      expect(row["data-box-showing"]).to eq("true")
      expect(doc.at_css("[data-shared-list='all']").text).to include("Your followers", "Dana Whitfield", "d••••@example.com")
      expect(response.body).not_to include("dana@example.com")
      expect(doc.at_css("[data-shared-list='all']").text).not_to include("Export")
      expect(response.body).not_to include("with Pro")

      get manage_shared_followers_download_path(list)
      expect(response).to redirect_to(manage_shared_followers_path)
      expect(flash[:alert]).to eq(SharedFollowers::NO_DOWNLOAD)
    end

    it "keeps the followers as the organization's own on every plan" do
      expect(theirs.followers.count).to eq(0)
      perform_enqueued_jobs { follow!("marcus@example.com", "Marcus Oyelaran") }

      expect(theirs.followers.pluck(:email)).to contain_exactly("dana@example.com", "marcus@example.com")
      expect(theirs.followers.through_others_only.count).to eq(2)
      # On Followers their addresses stay partly hidden, and can't be searched for.
      # The place they joined is the contractor's lists' to draw, so it is not
      # among "Where people join your list".
      get manage_newsletter_followers_path
      followers = Nokogiri::HTML(response.body)
      expect(followers.css("[data-followers] tbody tr").map { |row| row.css("td").map { |cell| cell.text.squish }.values_at(0, 1, 3) })
        .to contain_exactly([ "Dana Whitfield", "d••••@example.com", "Stars and Garters' ticket sales" ],
                            [ "Marcus Oyelaran", "m••••@example.com", "Stars and Garters' ticket sales" ])
      expect(response.body).not_to include("dana@example.com", "marcus@example.com")
      expect(followers.at_css("[data-where-people-join] [data-place]")).to be_nil
      get manage_newsletter_followers_path(q: "dana@")
      expect(response.body).not_to include("Dana Whitfield")
      get manage_newsletter_followers_path(q: "dana")
      expect(response.body).to include("Dana Whitfield")
      # Followers a shared list brought aren't its own doing in the section,
      # and they put Newsletters in the side list's main part.
      expect(OpenSections.own_things?(theirs, :mailing_lists)).to be(false)
      expect(OpenSections.in_main_list?(theirs, :mailing_lists)).to be(true)
    end

    it "changes the words on its box, and the seller is notified" do
      patch manage_shared_followers_words_path(list), params: { words: "News from Thea" }
      expect(response).to redirect_to(manage_shared_followers_path)
      expect(list.reload).to have_attributes(checkout_words: "News from Thea", words_changed_by: user, words_changed_by_organization: theirs)
      expect(owner.notifications.where(kind: "mailing_list_words_changed").count).to eq(1)
      follow_redirect!
      expect(response.body).to include("Stars and Garters is notified").and include("You last changed the text on")

      patch manage_shared_followers_words_path(list), params: { words: "x" * 81 }
      expect(flash[:alert]).to eq("Keep the text to 80 characters or fewer.")
      expect(list.reload.checkout_words).to eq("News from Thea")

      patch manage_shared_followers_words_path(list), params: { usual: "1", words: "anything" }
      expect(list.reload.checkout_words).to be_nil
    end

    it "switches its side off and on, which takes the box off the seller's checkout and removes nobody" do
      patch manage_shared_followers_offer_path(list), params: { offered: "0" }
      expect(list.reload.contractor_offers).to be(false)
      expect(MailingList.for_checkout(production)).not_to include(list)
      expect(list.followers.count).to eq(1)
      expect(owner.notifications.where(kind: "mailing_list_contractor_off").count).to eq(1)
      follow_redirect!
      row = Nokogiri::HTML(response.body).at_css("[data-seller-list='#{list.id}']")
      expect(row.text).to include("You switched this off")
      expect(row["data-box-showing"]).to eq("false")

      patch manage_shared_followers_offer_path(list), params: { offered: "1" }
      expect(list.reload.contractor_offers).to be(true)
      expect(MailingList.for_checkout(production)).to include(list)
    end

    it "can't touch a list that isn't shared with it" do
      elsewhere = create(:organization, :pro, name: "Another Venue")
      theirs_not = elsewhere.mailing_lists.create!(kind: "group", name: "Someone else", contractor: create(:contractor, organization: elsewhere))

      patch manage_shared_followers_offer_path(theirs_not), params: { offered: "0" }
      expect(response).to redirect_to(manage_shared_followers_path)
      expect(theirs_not.reload.contractor_offers).to be(true)
      patch manage_shared_followers_words_path(theirs_not), params: { words: "Mine now" }
      expect(theirs_not.reload.checkout_words).to be_nil
    end

    it "moves the list off My: My Followers opens the organization's own Followers page" do
      get my_followers_path
      expect(response).to redirect_to(manage_shared_followers_path)

      post set_organization_path(id: theirs.id), params: { return_to: manage_shared_followers_path }
      expect(response).to redirect_to(manage_shared_followers_path)
      post set_organization_path(id: theirs.id), params: { return_to: "https://example.com/elsewhere" }
      expect(response).not_to redirect_to("https://example.com/elsewhere")
    end

    it "opens Ticketing as the dates the other organization sells, not the paywall" do
      get manage_ticketing_path
      expect(response).to redirect_to(manage_sold_elsewhere_path)
      follow_redirect!
      expect(response.body).to include("Sell tickets of your own with Pro")
    end

    it "opens Contracts as the contracts written with it, and lists Contracts in the main part of the side list" do
      get manage_contracts_path
      expect(response).to redirect_to(manage_contracts_with_you_path)
      follow_redirect!

      expect(response).to have_http_status(:ok)
      expect(response.body).to include("The contracts other organizations have written with Thea Presents")
      expect(response.body).to include("Stars and Garters").and include("Write contracts of your own with Pro")
      # Ticketing, Mailing lists and Contracts have something in them; the
      # rest sit under More tools.
      expect(response.body).to include("More tools")
      expect(%i[ticketing mailing_lists contracts money].map { |feature| OpenSections.in_main_list?(theirs, feature) }).to all(be(true))
      expect(%i[staffing reports].map { |feature| OpenSections.in_main_list?(theirs, feature) }).to all(be(false))
    end

    it "opens Money as what its contracts pay" do
      get manage_money_index_path
      expect(response).to redirect_to(manage_contract_income_path)
      follow_redirect!

      expect(response).to have_http_status(:ok)
      expect(response.body).to include("What your contracts with other organizations pay")
      expect(response.body).to include("Paid by Stars and Garters").and include("Keep books of your own and pay your people with Pro")
    end

    it "opens the whole section for a Producer organization with nothing shared, under More tools until it is used" do
      list.update!(shared_with_contractor: false)
      get manage_mailing_lists_path
      expect(response).to have_http_status(:ok)
      expect(response.body).to include("New email").and include("Add people")
      expect(response.body).not_to include("with Pro")
      expect(Nokogiri::HTML(response.body).at_css("[data-from-others]")).to be_nil
    end
  end

  describe "in a connected organization on Pro" do
    it "makes the followers the organization's own, on a list of its own, and keeps bringing new ones" do
      follow!("dana@example.com", "Dana Whitfield")
      theirs = nil
      perform_enqueued_jobs { theirs = connected_organization!(comped_indefinitely: true) }

      received = theirs.mailing_lists.find_by!(source_list: list)
      expect(received.name).to eq("From Stars and Garters")
      expect(received.followers.pluck(:email)).to eq([ "dana@example.com" ])
      expect(received.followers.first.follower_sources.first.label).to start_with("From Stars and Garters")

      perform_enqueued_jobs { follow!("marcus@example.com", "Marcus Oyelaran") }
      expect(received.followers.pluck(:email)).to contain_exactly("dana@example.com", "marcus@example.com")

      sign_in(user)
      post set_organization_path(id: theirs.id)
      get manage_mailing_list_path(received)
      expect(response.body).to include("Shared through your contract").and include("Dana Whitfield")
    end

    # These followers are for use on CocoScout (Tim, 2026-12-06), on Pro too.
    it "hides their addresses, searches them by name only, and leaves them out of the export and connected tools" do
      follow!("dana@example.com", "Dana Whitfield")
      theirs = nil
      perform_enqueued_jobs { theirs = connected_organization!(comped_indefinitely: true) }
      received = theirs.mailing_lists.find_by!(source_list: list)
      own = Follower.for!(theirs, "own@example.com", name: "Own Person")
      received.mailing_list_memberships.create!(follower: own)
      own.follower_sources.create!(kind: "manual", mailing_list: received, occurred_at: Time.current)

      expect(theirs.followers.through_others_only.pluck(:email)).to eq([ "dana@example.com" ])
      expect(theirs.followers.downloadable.pluck(:email)).to eq([ "own@example.com" ])

      sign_in(user)
      post set_organization_path(id: theirs.id)
      get manage_mailing_list_path(received)
      expect(response.body).to include("Dana Whitfield").and include("d••••@example.com").and include("own@example.com")
      expect(response.body).not_to include("dana@example.com")
      expect(response.body).to include("is left out: those followers are for use on CocoScout")
      get manage_mailing_list_path(received), params: { q: "dana@" }
      expect(response.body).not_to include("Dana Whitfield")
      get manage_mailing_list_path(received), params: { q: "own@" }
      expect(response.body).to include("Own Person")

      csv, count = FollowersExportJob.new.send(:list_csv, received)
      expect(count).to eq(1)
      expect(csv).to include("own@example.com")
      expect(csv).not_to include("dana@example.com")
    end

    it "never re-adds someone who unsubscribed from the organization, and never takes anyone away" do
      theirs = nil
      perform_enqueued_jobs { theirs = connected_organization!(comped_indefinitely: true) }
      Follower.for!(theirs, "dana@example.com").update!(status: "unsubscribed")
      perform_enqueued_jobs { follow!("dana@example.com", "Dana Whitfield") }
      perform_enqueued_jobs { follow!("marcus@example.com", "Marcus Oyelaran") }

      received = theirs.mailing_lists.find_by!(source_list: list)
      expect(received.followers.pluck(:email)).to eq([ "marcus@example.com" ])

      # Sharing stops: the ones already theirs stay.
      list.update!(shared_with_contractor: false)
      expect(SharedFollowers.sync!(theirs)).to eq(0)
      expect(received.reload.followers.pluck(:email)).to eq([ "marcus@example.com" ])
    end
  end
end
