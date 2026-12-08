# frozen_string_literal: true

require "rails_helper"

# Followers through the contract (Tim, 2026-11-17; turned around 2026-12-07:
# "It's not really our list, it's their list"): the selling organization's
# checkout offers the contractor's mailing list. The people who tick the
# box follow the contractor. On My when the contract isn't connected to an
# organization of their own; that organization's own followers, on its main
# list, once it is. The seller keeps the box (Newsletters settings), never
# a list of people.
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
  let!(:list) { MailingList.create!(organization: venue, kind: "group", name: "Thea's shows", contractor: contractor) }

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
    it "puts the contractor's box on every production under a live contract, after the main list, naming the contractor" do
      boxes = MailingList.for_checkout(production)

      # The main list comes first, then the production's own (Tim, 2026-11-17).
      expect(boxes.map(&:name)).to eq([ "Stars and Garters", "Thea's shows" ])
      # A contractor's box names the contractor (Tim, 2026-12-06).
      expect(boxes.last.box_words).to eq("Send me news about upcoming Thea Example shows")
    end

    it "leaves when the contract is no longer live, and isn't on a production the contractor has nothing to do with" do
      other = create(:production, organization: venue, name: "House Show")
      expect(MailingList.for_checkout(other).map(&:name)).to eq([ "Stars and Garters" ])

      contract.update_columns(status: "completed")
      expect(MailingList.for_checkout(production).map(&:name)).to eq([ "Stars and Garters" ])
    end
  end

  # Tim, 2026-12-07: "I don't need to have like access to all 40 lists."
  describe "Contractors' mailing lists, in Newsletters settings" do
    let(:page) { manage_mailing_list_settings_path(section: "contractors") }

    before do
      TicketingProfile.for(venue).update!(enabled: true)
      sign_in(owner)
      post set_organization_path(id: venue.id)
    end

    it "lists each contractor's box with its words, its checkouts, and a count, and never a person" do
      follow!("dana@example.com", "Dana Whitfield")
      get page

      expect(response).to have_http_status(:ok)
      doc = Nokogiri::HTML(response.body)
      row = doc.at_css("[data-contractor-box='#{list.id}']")
      expect(row.text.squish).to include("Thea Example", "Send me news about upcoming Thea Example shows", "The Holly Problem", "1 joined", "Change text")
      expect(row["data-contractor-box-on"]).to eq("true")
      expect(row.at_css("form[action^='#{manage_mailing_list_settings_contractor_path(list)}'] input[type=checkbox]")["class"]).to include("sr-only").or include("accent-pink-500")
      expect(doc.at_css("[data-contractor-boxes]").text).to include("The people who tick the box follow the contractor, not you.")
      expect(response.body).not_to include("Dana Whitfield", "dana@example.com", "d••••@")
      # The section is in the settings' side list.
      expect(doc.css("a[href='#{page}']")).to be_present
    end

    it "is where a box's old list page leads, and the box is not among the organization's lists" do
      get manage_mailing_list_path(list)
      expect(response).to redirect_to(page)

      expect(venue.mailing_lists).not_to include(list)
      get manage_mailing_lists_path
      expect(response.body).not_to include(manage_mailing_list_path(list))
    end

    it "switches the organization's side off and on for every checkout at once, and removes nobody" do
      other = create(:production, organization: venue, production_type: "third_party", name: "A Second Show")
      second = create(:contract, :active, organization: venue, production: other, contractor: contractor,
                                          contractor_name: contractor.name, contractor_email: contractor.email)
      follow!("dana@example.com", "Dana Whitfield")

      patch manage_mailing_list_settings_contractor_path(list), params: { offered: "0" }
      expect(response).to redirect_to(page)
      expect(flash[:notice]).to eq("Your checkout no longer offers Thea Example's mailing list. The people who already joined still follow Thea Example.")
      expect([ contract, second ].map { |one| one.reload.offers_mailing_list }).to eq([ false, false ])
      expect(MailingList.for_checkout(production) + MailingList.for_checkout(other)).not_to include(list)
      expect(list.mailing_list_memberships.count).to eq(1)

      follow_redirect!
      expect(Nokogiri::HTML(response.body).at_css("[data-contractor-box='#{list.id}']")["data-contractor-box-on"]).to eq("false")
      get manage_mailing_list_settings_path(section: "contractors", show: "on")
      expect(response.body).to include("No contractors here")
      get manage_mailing_list_settings_path(section: "contractors", show: "off")
      expect(response.body).to include("Thea Example")

      patch manage_mailing_list_settings_contractor_path(list), params: { offered: "1" }
      expect(flash[:notice]).to eq("Your checkout offers Thea Example's mailing list again.")
      expect([ contract, second ].map { |one| one.reload.offers_mailing_list }).to eq([ true, true ])
    end

    it "finds a contractor by name, and shows the contractor's own switch as the contractor's" do
      get manage_mailing_list_settings_path(section: "contractors", q: "nobody")
      expect(response.body).to include("No contractors here")
      get manage_mailing_list_settings_path(section: "contractors", q: "thea")
      expect(Nokogiri::HTML(response.body).at_css("[data-contractor-box='#{list.id}']")).to be_present

      list.update!(contractor_offers: false)
      get page
      row = Nokogiri::HTML(response.body).at_css("[data-contractor-box='#{list.id}']")
      expect(row.text).to include("Switched off by Thea Example")
      expect(row.at_css("form")).to be_nil
      expect(row["data-contractor-box-on"]).to eq("false")
    end

    it "can't switch another organization's box, and isn't in the side list when the checkout offers no contractor's list" do
      elsewhere = create(:organization, :pro, name: "Another Venue")
      theirs = MailingList.create!(organization: elsewhere, kind: "group", name: "Someone else", contractor: create(:contractor, organization: elsewhere))
      patch manage_mailing_list_settings_contractor_path(theirs), params: { offered: "0" }
      expect(response).to have_http_status(:not_found)

      list.update!(archived_at: Time.current)
      get manage_mailing_list_settings_path(section: "replies")
      expect(Nokogiri::HTML(response.body).css("a[href='#{page}']")).to be_empty
      get page
      expect(response.body).to include("Your checkout doesn't offer a contractor's mailing list.")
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
      expect(response).to redirect_to(manage_mailing_list_settings_path(section: "contractors"))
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
      # Whoever ticks the box is fed to the contractor's organization (a job in real use).
      perform_enqueued_jobs { follow!("dana@example.com", "Dana Whitfield") }
      sign_in(user)
      post set_organization_path(id: theirs.id)
    end

    it "opens the whole section, with each seller's box on Followers, the followers with hidden addresses, and no download" do
      get manage_mailing_lists_path
      expect(response).to have_http_status(:ok)
      get manage_newsletter_followers_path
      expect(response).to have_http_status(:ok)

      doc = Nokogiri::HTML(response.body)
      section = doc.at_css("[data-from-ticket-sales]")
      expect(section.text.squish).to include("At other organizations' checkouts",
                                             "Organizations that sell your tickets offer your mailing list at their checkout. The people who tick the box follow you.")
      row = section.at_css("[data-seller-list='#{list.id}']")
      expect(row.text.squish).to include("Stars and Garters", "for The Holly Problem", "1 follower joined here", "Send me news about upcoming Thea Presents shows", "Change text")
      expect(row["data-box-showing"]).to eq("true")
      expect(doc.at_css("[data-followers]").text).to include("Dana Whitfield", "d••••@example.com", "Joined through Stars and Garters")
      expect(response.body).not_to include("dana@example.com")
      expect(response.body).not_to include("with Pro")
      # One place to have joined from: no "Joined from" filter at all (Tim, 2026-12-07).
      expect(response.body).not_to include("Joined from")

      # The page this used to be opens Followers.
      get manage_shared_followers_path
      expect(response).to redirect_to(manage_newsletter_followers_path)
      get manage_shared_followers_download_path(list)
      expect(response).to redirect_to(manage_newsletter_followers_path)
      expect(flash[:alert]).to eq(SharedFollowers::NO_DOWNLOAD)
    end

    # Tim, 2026-12-07: "a single dropdown that's our sophisticated dropdown",
    # never a pill for each organization.
    it "names each seller in the one Joined from dropdown once there is more than one place" do
      own = Follower.for!(theirs, "own@example.com", name: "Own Person")
      MailingList.main_for!(theirs).mailing_list_memberships.create!(follower: own)
      own.follower_sources.create!(kind: "manual", mailing_list: MailingList.main_for!(theirs), occurred_at: Time.current)

      get manage_newsletter_followers_path
      text = Nokogiri::HTML(response.body).at_css("[data-followers-table]").text.squish
      expect(text).to include("Joined from", "Everywhere · 2", "Stars and Garters · 1", "Added by hand · 1")
      expect(text).not_to include("Another organization's ticket sales")

      get manage_newsletter_followers_path, params: { from: "box-#{list.id}" }
      names = Nokogiri::HTML(response.body).css("[data-followers] tbody tr td:first-child").map { |cell| cell.text.squish }
      expect(names).to eq([ "Dana Whitfield" ])
    end

    it "keeps the followers as the organization's own on every plan" do
      expect(theirs.followers.pluck(:email)).to eq([ "dana@example.com" ])
      perform_enqueued_jobs { follow!("marcus@example.com", "Marcus Oyelaran") }

      expect(theirs.followers.pluck(:email)).to contain_exactly("dana@example.com", "marcus@example.com")
      expect(theirs.followers.through_others_only.count).to eq(2)
      # On Followers their addresses stay partly hidden, and can't be searched for.
      # The seller's checkout is a place of its own in "Where people join your
      # list", so the box never says nobody follows an organization whose
      # followers all joined there (Tim, 2026-12-07, on Dan Feltey's page).
      get manage_newsletter_followers_path
      followers = Nokogiri::HTML(response.body)
      expect(followers.css("[data-followers] tbody tr").map { |row| row.css("td").map { |cell| cell.text.squish }.values_at(0, 1, 3) })
        .to contain_exactly([ "Dana Whitfield", "d••••@example.com", "Joined through Stars and Garters" ],
                            [ "Marcus Oyelaran", "m••••@example.com", "Joined through Stars and Garters" ])
      expect(response.body).not_to include("dana@example.com", "marcus@example.com")
      join = followers.at_css("[data-where-people-join]")
      expect(join.text.squish).to include("2 following you", "Stars and Garters", "People who tick your box at Stars and Garters' checkout")
      expect(join.text).not_to include("Nobody follows you yet")
      expect(join.css("[data-place]").map { |row| [ row["data-place"], row.at_css(".tabular-nums").text ] }).to eq([ [ "box-#{list.id}", "2" ] ])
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
      expect(response).to redirect_to(manage_newsletter_followers_path)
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
      theirs_not = MailingList.create!(organization: elsewhere, kind: "group", name: "Someone else", contractor: create(:contractor, organization: elsewhere))

      patch manage_shared_followers_offer_path(theirs_not), params: { offered: "0" }
      expect(response).to redirect_to(manage_newsletter_followers_path)
      expect(theirs_not.reload.contractor_offers).to be(true)
      patch manage_shared_followers_words_path(theirs_not), params: { words: "Mine now" }
      expect(theirs_not.reload.checkout_words).to be_nil
    end

    it "moves the list off My: My Followers opens the organization's own Followers page" do
      get my_followers_path
      expect(response).to redirect_to(manage_newsletter_followers_path)

      post set_organization_path(id: theirs.id), params: { return_to: manage_newsletter_followers_path }
      expect(response).to redirect_to(manage_newsletter_followers_path)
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
      list.update!(archived_at: Time.current)
      get manage_mailing_lists_path
      expect(response).to have_http_status(:ok)
      expect(response.body).to include("New email")
      expect(response.body).not_to include("with Pro")
      get manage_newsletter_followers_path
      expect(response).to have_http_status(:ok)
      expect(response.body).to include("Add people")
      expect(Nokogiri::HTML(response.body).at_css("[data-from-ticket-sales]")).to be_nil
    end
  end

  # Tim, 2026-12-07: "it's their list, it should be their list on their
  # account... we should be feeding it."
  describe "in a connected organization, on any plan" do
    it "makes the followers the organization's own, on its main list, with where they joined, and keeps bringing new ones" do
      follow!("dana@example.com", "Dana Whitfield")
      theirs = nil
      perform_enqueued_jobs { theirs = connected_organization! }

      main = MailingList.main_for!(theirs)
      expect(MailingList.where(organization_id: theirs.id).to_a).to eq([ main ])
      expect(main.followers.pluck(:email)).to eq([ "dana@example.com" ])
      source = main.followers.first.follower_sources.first
      expect(source).to have_attributes(kind: "shared", mailing_list_id: list.id)
      expect(source.label).to start_with("From Stars and Garters")
      expect(SharedFollowers.joined_through(theirs, list).pluck(:email)).to eq([ "dana@example.com" ])

      perform_enqueued_jobs { follow!("marcus@example.com", "Marcus Oyelaran") }
      expect(main.followers.pluck(:email)).to contain_exactly("dana@example.com", "marcus@example.com")

      sign_in(user)
      post set_organization_path(id: theirs.id)
      get manage_mailing_list_path(main)
      expect(response.body).to include("Dana Whitfield").and include("From Stars and Garters")
    end

    # These followers are for use on CocoScout (Tim, 2026-12-06), on Pro too.
    it "hides their addresses, searches them by name only, and leaves them out of the export and connected tools" do
      follow!("dana@example.com", "Dana Whitfield")
      theirs = nil
      perform_enqueued_jobs { theirs = connected_organization!(comped_indefinitely: true) }
      main = MailingList.main_for!(theirs)
      own = Follower.for!(theirs, "own@example.com", name: "Own Person")
      main.mailing_list_memberships.create!(follower: own)
      own.follower_sources.create!(kind: "manual", mailing_list: main, occurred_at: Time.current)

      expect(theirs.followers.through_others_only.pluck(:email)).to eq([ "dana@example.com" ])
      expect(theirs.followers.downloadable.pluck(:email)).to eq([ "own@example.com" ])

      sign_in(user)
      post set_organization_path(id: theirs.id)
      get manage_mailing_list_path(main)
      expect(response.body).to include("Dana Whitfield").and include("d••••@example.com").and include("own@example.com")
      expect(response.body).not_to include("dana@example.com")
      expect(response.body).to include("is left out: those followers are for use on CocoScout")
      get manage_mailing_list_path(main), params: { q: "dana@" }
      expect(response.body).not_to include("Dana Whitfield")
      get manage_mailing_list_path(main), params: { q: "own@" }
      expect(response.body).to include("Own Person")

      csv, count = FollowersExportJob.new.send(:list_csv, main)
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

      main = MailingList.main_for!(theirs)
      expect(main.followers.pluck(:email)).to eq([ "marcus@example.com" ])

      # The seller's box is archived: the ones already theirs stay.
      list.update!(archived_at: Time.current)
      expect(SharedFollowers.sync!(theirs)).to eq(0)
      expect(main.reload.followers.pluck(:email)).to eq([ "marcus@example.com" ])
    end

    it "brings each person once: someone the organization takes off its list is not put back" do
      follow!("dana@example.com", "Dana Whitfield")
      theirs = nil
      perform_enqueued_jobs { theirs = connected_organization! }
      main = MailingList.main_for!(theirs)
      main.mailing_list_memberships.destroy_all

      expect(SharedFollowers.sync!(theirs)).to eq(0)
      expect(main.reload.followers).to be_empty
      # Someone new still arrives.
      perform_enqueued_jobs { follow!("marcus@example.com", "Marcus Oyelaran") }
      expect(main.reload.followers.pluck(:email)).to eq([ "marcus@example.com" ])
    end

    it "keeps someone who only ticked the contractor's box out of what the seller can email" do
      dana = follow!("dana@example.com", "Dana Whitfield")

      expect(dana.following?).to be(false)
      expect(venue.followers.following).not_to include(dana)
      MailingList.main_for!(venue).mailing_list_memberships.create!(follower: dana)
      expect(dana.reload.following?).to be(true)
      expect(venue.followers.following).to include(dana)
    end
  end
end
