# frozen_string_literal: true

require "rails_helper"

# One show, two organizations, through the pages: the contractor's connect
# steps, the other organization's answer, and what each side then sees of
# the dates and their ticket sales.
RSpec.describe "Contract connections", type: :request, landing: false do
  let(:password) { "Password123!" }
  # The organization that wrote the contract and sells the tickets.
  let!(:owner) { create(:user, password: password) }
  let!(:owner_person) { create(:person, user: owner) }
  let!(:venue) { create(:organization, :pro, owner: owner, name: "Stars and Garters") }
  let!(:location) { create(:location, organization: venue, name: "Main room") }
  # The contractor, who runs an organization of their own.
  let!(:user) { create(:user, password: password) }
  let!(:person) { create(:person, user: user, name: "Thea Example") }
  let!(:theirs) { create(:organization, :pro, owner: user, name: "The Holly Problem") }
  let!(:contractor) { create(:contractor, organization: venue, person: person) }
  let!(:production) { create(:production, organization: venue, production_type: "third_party", name: "The Holly Problem") }
  let!(:contract) do
    create(:contract, :active, organization: venue, production: production, contractor: contractor,
                               contractor_name: contractor.name, contractor_email: contractor.email)
  end
  let(:night) { 3.weeks.from_now.in_time_zone(venue.time_zone).change(hour: 20, min: 0) }
  let!(:rental) { contract.space_rentals.create!(location: location, starts_at: night, ends_at: night + 2.hours, confirmed: true) }
  let!(:contract_show) { production.shows.create!(date_and_time: night, duration_minutes: 120, location: location, space_rental: rental) }
  let!(:their_production) { create(:production, organization: theirs, name: "The Holly Problem") }
  let!(:their_location) { create(:location, organization: theirs) }

  before do
    create(:organization_role, :manager, user: owner, organization: venue)
    create(:organization_role, :manager, user: user, organization: theirs)
    user.update!(default_person: person)
    owner.update!(default_person: owner_person)
    venue.update!(contract_notification_user_ids: [ owner.id ])
  end

  def sign_in(who)
    post handle_signin_path, params: { email_address: who.email_address, password: password }
  end

  def connected!
    connection = ContractConnections.request!(contract: contract, user: user, organization: theirs, production: their_production)
    ContractConnections.accept!(connection, user: owner)
  end

  # The other organization opens its box office and puts the date on sale.
  def on_sale!
    TicketingProfile.for(venue).update!(enabled: true)
    listing = create(:ticket_listing, organization: venue, production: production, show: contract_show, status: "on_sale")
    listing
  end

  describe "the contractor's steps" do
    before { sign_in(user) }

    # It was offered on My Contracts until 2026-12-04; My Contracts now
    # opens their organization's Contracts, where the offer is a box at the top.
    it "offers to connect in their own organization's Contracts, to someone who runs an organization" do
      get my_contracts_path
      expect(response).to redirect_to(manage_contracts_with_you_path)
      follow_redirect!

      expect(response.body).to include("data-place-contracts", "Connect this contract to your organization, The Holly Problem", "Connect it to your organization")
    end

    it "walks through what it does, the production, and what they'll see" do
      get my_connect_contract_path(contract)
      expect(response).to have_http_status(:ok)
      expect(response.body).to include("Connect your Stars and Garters contract to The Holly Problem")
      # Who the contract is with and what it's for, not "X is your show, and you run it in X".
      expect(response.body).to include("Stars and Garters has a contract with #{contractor.name} to present The Holly Problem.")
        .and include("You also run an organization of your own on CocoScout, The Holly Problem.")
        .and include("the dates, ticket sales, and mailing lists")

      get my_connect_contract_production_path(contract)
      expect(response.body).to include("Where would you like these dates to go?").and include("Same as Stars and Garters&#39; contract").and include("Create a new production for them")

      # Nothing of theirs to weigh: the dates step passes straight through.
      get my_connect_contract_dates_path(contract, organization_id: theirs.id, production: their_production.id)
      expect(response).to redirect_to(my_connect_contract_review_path(contract, organization_id: theirs.id, production: their_production.id))

      get my_connect_contract_review_path(contract, organization_id: theirs.id, production: their_production.id)
      expect(response.body).to include("Connect").and include("What Stars and Garters will see").and include("Review and connect").and include("your dates that aren't on the contract")
    end

    it "asks about a date of theirs on the same day at another time" do
      their_production.shows.create!(date_and_time: night - 30.minutes, duration_minutes: 120, location: their_location, secondary_name: "Holly at S&G")

      get my_connect_contract_dates_path(contract, organization_id: theirs.id, production: their_production.id)

      expect(response).to have_http_status(:ok)
      expect(response.body).to include("are these the same show?").and include("not sure yet").and include("Keep 7:30 PM as the call time")
    end

    it "understands a date entered with the booking's start time, and one that already has a call time" do
      # The room is booked from 6:00; the show itself is at 8:00.
      rental.update!(starts_at: night - 2.hours, ends_at: night + 2.hours, event_starts_at: night, event_ends_at: night + 90.minutes)
      entered = their_production.shows.create!(date_and_time: night - 2.hours, duration_minutes: 240, location: their_location, secondary_name: "Holly load-in")

      get my_connect_contract_dates_path(contract, organization_id: theirs.id, production: their_production.id)

      expect(response.body).to include("which is exactly when your booking at Stars and Garters begins")
        .and include("The room is booked from 6:00 PM to 10:00 PM")
        .and include("Keep 6:00 PM as the call time")
      # Likely the same show, so that's where the question starts; it's still theirs to change.
      expect(response.body).to match(/name="pair\[#{contract_show.id}\]" value="#{entered.id}" checked/)

      entered.update_columns(call_time: night - 75.minutes, call_time_enabled: true)
      get my_connect_contract_dates_path(contract, organization_id: theirs.id, production: their_production.id)
      expect(response.body).to include("with the cast called for 6:45 PM").and include("Your 6:45 PM call time stays as it is.")
    end

    it "carries the answers about their dates through to the last step and into the request" do
      near = their_production.shows.create!(date_and_time: night - 30.minutes, duration_minutes: 120, location: their_location)
      answers = { organization_id: theirs.id, production: their_production.id, pair: { contract_show.id.to_s => near.id.to_s }, call: { contract_show.id.to_s => "1" } }

      get my_connect_contract_review_path(contract, answers)
      expect(response).to have_http_status(:ok)
      expect(response.body).to include("1 will be treated as the same show")

      post my_connect_contract_path(contract), params: answers
      expect(ContractConnection.last.date_answers).to include("pairs" => { contract_show.id.to_s => near.id }, "calls" => [ contract_show.id.to_s ])
    end

    it "connects at once, and lands them in their organization's Contracts" do
      expect do
        post my_connect_contract_path(contract), params: { organization_id: theirs.id, production: their_production.id }
      end.to change(ContractConnection, :count).by(1)
      # Sending the contract was the other organization's yes (Tim,
      # 2026-11-30): there is no request for it to answer.
      expect(ContractConnection.last).to be_connected
      expect(response).to redirect_to(manage_contracts_with_you_path)
      follow_redirect!
      expect(response.body).to include("is now connected to your organization, The Holly Problem").and include("The contracts other organizations have written with The Holly Problem")
    end

    it "puts the offer away with Not now, leaving a quiet link, and takes it off their organization's home" do
      get manage_path
      expect(response.body).to include("Your show is booked at Stars and Garters")

      patch my_contract_connection_not_now_path(contract)
      expect(contract.reload.connect_offer_dismissed_at).to be_present

      get my_contract_path(contract)
      follow_redirect!
      expect(response.body).to include("Connect to your organization")
      expect(response.body).not_to include("Connect your organization", "data-place-contracts")
      get manage_path
      expect(response.body).not_to include("Your show is booked at Stars and Garters")
    end

    it "asks for a bank only when a contract has something to pay them, and says who pays" do
      get my_contracts_path
      follow_redirect!
      expect(response.body).not_to include("Connect a bank account for your contract payments")

      create(:contract_payment, contract: contract, show: contract_show, direction: "outgoing", amount: 300, description: "Their share")
      get my_contracts_path
      follow_redirect!
      expect(response.body).to include("Connect a bank account for your contract payments")
        .and include("What Stars and Garters pays you under your contract")
    end

    it "offers to start a new production from the contract, on the production wizard's first step" do
      get manage_productions_wizard_path
      follow_redirect! while response.redirect?

      expect(response.body).to include("Is this the show that Stars and Garters has under contract").and include("Start from the contract")
        .and include(my_connect_contract_production_path(contract, organization_id: theirs.id))
    end

    it "shows a contractor with no organization what connecting does, and how to start one" do
      theirs.update!(owner: create(:user))
      OrganizationRole.where(user: user, organization: theirs).destroy_all

      get my_connect_contract_path(contract)
      expect(response).to have_http_status(:ok)
      expect(response.body).to include("in an organization of your own").and include("Create your organization")
      expect(response.body).not_to include("Continue")

      get my_connect_contract_production_path(contract)
      expect(response).to redirect_to(my_contract_path(contract))
    end

    it "is only the contractor's: a stranger with an organization is turned away" do
      stranger = create(:user, password: password)
      create(:person, user: stranger)
      create(:organization, owner: stranger)
      sign_in(stranger)

      get my_connect_contract_path(contract)
      expect(response).to redirect_to(my_contracts_path)
      expect { post my_connect_contract_path(contract), params: { organization_id: theirs.id, production: their_production.id } }
        .not_to change(ContractConnection, :count)
    end
  end

  describe "the other organization's answer" do
    # A request from before connecting became immediate (Tim, 2026-11-30):
    # the rows that were waiting then can still be answered.
    let!(:connection) do
      contract.connections.create!(organization: venue, linked_organization: theirs, linked_production: their_production,
                                   requested_by: user, note: "So my team can see sales.")
    end

    before { sign_in(owner) }

    it "shows the request above the contract, with what each side gets" do
      get manage_contract_path(contract)

      expect(response.body).to include("requests to connect this contract").and include("also runs an organization on CocoScout, called The Holly Problem")
        .and include("So my team can see sales.").and include("Accept")
      expect(response.body).not_to include("Later contracts with")
    end

    it "lets the organization go back to its own images on its ticket page, and to theirs again" do
      post accept_connection_manage_contract_path(contract)
      get manage_contract_path(contract)
      expect(response.body).to include("Images on your ticket page").and include("Use our own instead")

      patch connection_images_manage_contract_path(contract), params: { use_own_images: "1" }
      expect(connection.reload.use_own_images).to be(true)
      follow_redirect!
      expect(response.body).to include("using your own images and description")
    end

    it "says who the contractor is on CocoScout on the contractor's page, once connected" do
      post accept_connection_manage_contract_path(contract)
      get manage_contractor_path(contractor)

      expect(response.body).to include("On CocoScout as").and include("The Holly Problem")
    end

    it "accepts: the dates go into their production, and the contract says who they are" do
      post accept_connection_manage_contract_path(contract)

      expect(connection.reload).to have_attributes(status: "connected")
      expect(their_production.shows.where(linked_show: contract_show)).to exist
      get manage_contract_path(contract)
      expect(response.body).to include("On CocoScout as The Holly Problem").and include("Who sees ticket sales")
    end

    it "declines with a note" do
      post decline_connection_manage_contract_path(contract), params: { answer_note: "After the run." }

      expect(connection.reload).to have_attributes(status: "declined", answer_note: "After the run.")
    end

    it "has no way to disconnect the contract from this side: the contractor moves it" do
      ContractConnections.accept!(connection, user: owner)
      get manage_contract_path(contract)

      expect(response.body).to include("On CocoScout as The Holly Problem")
      expect(response.body).not_to include("Unlink")
    end

    it "has nothing on an unconnected contract about notifying the contractor: contracts connect by themselves" do
      connection.destroy!
      get manage_contract_path(contract)
      expect(response.body).not_to include("run this show on CocoScout too?")
      expect(response.body).not_to include("Notify #{contractor.name}")
    end

    it "never reaches another organization's contract" do
      other = create(:organization, :pro)
      other_production = create(:production, organization: other, production_type: "third_party")
      theirs_elsewhere = create(:contract, :active, organization: other, production: other_production)

      post accept_connection_manage_contract_path(theirs_elsewhere)
      expect(response).to have_http_status(:not_found)
    end
  end

  describe "what the contractor's organization then sees" do
    let!(:connection) { connected! }
    let(:followed) { their_production.shows.find_by!(linked_show: contract_show) }

    it "lists the connection, with who sees the sales, and nothing to unlink or move with one organization" do
      sign_in(user)
      get manage_connections_path

      expect(response).to have_http_status(:ok)
      expect(response.body).to include("Stars and Garters").and include("1 of 1 in your production").and include("Who in The Holly Problem sees")
      expect(response.body).not_to include("Unlink", "Move this contract")
    end

    it "opens a contract's settings from its card in Contracts, and comes back to them" do
      sign_in(user)
      post set_organization_path(id: theirs.id)
      get manage_contract_with_you_path(contract)
      expect(response.body).to include("Dates, ticket sales, and payments").and include(manage_connection_path(connection))

      get manage_connection_path(connection)
      expect(response).to have_http_status(:ok)
      expect(response.body).to include("Your contract with Stars and Garters").and include("Who in The Holly Problem sees")
      expect(response.body).to include(%(href="#{manage_contracts_with_you_path}"))

      patch manage_connection_path(connection), params: { connection: { cast_sales: "nothing" } }
      expect(response).to redirect_to(manage_connection_path(connection))

      # No item of its own in the organization's menu while the contract lives here.
      get manage_path
      expect(response.body).not_to include(%(href="#{manage_connections_path}"))
    end

    it "saves who sees the sales" do
      sign_in(user)
      patch manage_connection_path(connection), params: { connection: { cast_sales: "nothing", team_viewer_sales: "nothing" } }
      expect(connection.reload).to have_attributes(cast_sales: "nothing", team_viewer_sales: "nothing")
    end

    describe "Move this contract, for a contractor who runs another organization" do
      let!(:elsewhere) { create(:organization, owner: user, name: "Another Company") }

      before do
        create(:organization_role, :manager, user: user, organization: elsewhere)
        sign_in(user)
        post set_organization_path(id: theirs.id)
      end

      it "offers it on the connection, and walks the connect steps for the other organization" do
        get manage_connections_path
        expect(response.body).to include("Move this contract").and include(my_connect_contract_production_path(contract, move: 1))

        get my_connect_contract_production_path(contract, move: 1)
        expect(response).to have_http_status(:ok)
        expect(response.body).to include("This contract is in The Holly Problem now").and include("Another Company")
        expect(response.body).not_to include("What connecting does")

        get my_connect_contract_review_path(contract, move: 1, organization_id: elsewhere.id, production: "new", new_name: "The Holly Problem")
        expect(response.body).to include("Review and move").and include("What should happen to the 1 date still to come in The Holly Problem, in The Holly Problem?")
      end

      it "moves it, leaving the coming dates behind as the first organization's own when they're kept" do
        post my_connect_contract_path(contract), params: { move: 1, organization_id: elsewhere.id, production: "new", new_name: "The Holly Problem", dates: "keep" }

        expect(response).to redirect_to(manage_contracts_with_you_path)
        expect(connection.reload.status).to eq("unlinked")
        moved = contract.connections.connected.sole
        expect(moved.linked_organization).to eq(elsewhere)
        expect(moved.linked_production.shows.where(linked_show: contract_show)).to exist
        expect(their_production.shows.count).to eq(1)
        expect(their_production.shows.first.linked_show_id).to be_nil

        # The first organization still has the date it kept, and can remove it.
        post set_organization_path(id: theirs.id)
        get manage_connections_path
        expect(response.body).to include("1 coming date from this contract is still in The Holly Problem as your own")
        get manage_show_path(their_production, their_production.shows.first)
        expect(response.body).to include("That connection has ended")
        post manage_connection_remove_dates_path(connection)
        expect(their_production.shows.count).to eq(0)
      end

      it "removes the coming dates from the first organization when that's chosen" do
        post my_connect_contract_path(contract), params: { move: 1, organization_id: elsewhere.id, production: "new", new_name: "The Holly Problem", dates: "remove" }

        expect(their_production.shows.count).to eq(0)
        expect(contract.connections.connected.sole.linked_organization).to eq(elsewhere)
      end

      it "doesn't move it back to where it is, or for another manager who isn't the contractor" do
        post my_connect_contract_path(contract), params: { move: 1, organization_id: theirs.id, production: their_production.id }
        expect(connection.reload).to be_connected

        other = create(:user, password: password)
        create(:person, user: other)
        create(:organization_role, :manager, user: other, organization: theirs)
        create(:organization_role, :manager, user: other, organization: elsewhere)
        get signout_path
        sign_in(other)
        post my_connect_contract_path(contract), params: { move: 1, organization_id: elsewhere.id, production: "new", new_name: "X" }
        expect(connection.reload).to be_connected
      end
    end

    it "shows the date as booked there, at their venue, with nothing to move or delete" do
      sign_in(user)
      get manage_show_path(their_production, followed)

      expect(response).to have_http_status(:ok)
      expect(response.body).to include("Booked at Stars and Garters").and include("Main room")
      expect(response.body).not_to include("Cancel Show")
      expect(response.body).not_to include("Transfer Show")

      get manage_edit_show_path(their_production, followed)
      expect(response.body).to include("This date is booked at Stars and Garters")
    end

    it "shows the other organization's ticket numbers, read-only, on the date, the production and its sales page" do
      on_sale!
      sign_in(user)

      get manage_show_path(their_production, followed)
      expect(response.body).to include("Tickets at Stars and Garters").and include("See ticket sales")

      get manage_production_sales_path(their_production)
      expect(response).to have_http_status(:ok)
      expect(response.body).to include("is selling at Stars and Garters").and include("stay with Stars and Garters")

      get manage_production_path(their_production)
      expect(response.body).to include("Sold by Stars and Garters")
    end

    # Newsletters, step 1 (Tim, 2026-12-06): a small line for the producer,
    # in the moment, about what the other organization's checkout box brought.
    it "says on its sales page how many online buyers chose to follow, and nothing until somebody has" do
      listing = on_sale!
      list = MailingList.create!(organization: venue, kind: "group", contractor: contractor, name: contractor.name, shared_with_contractor: true,
                                         box_notified_at: 3.days.ago)
      buy = lambda do |email, ticked: false, channel: "online", at: 1.day.ago|
        create(:ticket_order, ticket_listing: listing, status: "paid", channel: channel, buyer_email: email, paid_at: at,
                              follow_list_ids: ticked ? [ list.id ] : [])
      end
      sign_in(user)

      buy.call("one@example.com")
      get manage_production_sales_path(their_production)
      expect(response.body).not_to include("data-follow-line")

      buy.call("two@example.com", ticked: true)
      buy.call("two@example.com", ticked: true)             # the same person again
      buy.call("three@example.com", ticked: true, channel: "embed")
      buy.call("door@example.com", channel: "door_card")    # never shown the box
      buy.call("early@example.com", at: 10.days.ago)        # before the box was offered
      get manage_production_sales_path(their_production)
      line = Nokogiri::HTML(response.body).at_css("[data-follow-line]").text.squish
      expect(line).to eq("2 of the 3 people who bought online chose to follow The Holly Problem. See your followers")
    end

    it "shows the people who manage it what the contract pays for a date, and never the production team" do
      on_sale!
      create(:contract_payment, contract: contract, show: contract_show, direction: "outgoing", amount: 412.50,
                                due_date: contract_show.date_and_time.to_date + 3.days, description: "Their share")
      sign_in(user)

      get manage_show_path(their_production, followed)
      expect(response.body).to include("data-followed-contract-box").and include("You get").and include("Payments go to #{contractor.name}.")

      get manage_production_sales_path(their_production)
      expect(response.body).to include("What the contract pays").and include("$412.50")

      # A production team manager sees the numbers their organization chose, not the money.
      teammate = create(:user, password: password)
      create(:person, user: teammate)
      create(:organization_role, user: teammate, organization: theirs, company_role: "member")
      ProductionPermission.create!(user: teammate, production: their_production, role: "manager")
      get signout_path
      sign_in(teammate)
      post set_organization_path(id: theirs.id)
      get manage_production_sales_path(their_production)
      expect(response).to have_http_status(:ok), "went to #{response.location}"
      expect(response.body).not_to include("What the contract pays")
      get manage_show_path(their_production, followed)
      expect(response.body).not_to include("data-followed-contract-box")
    end

    it "lets another manager of the contractor's organization give comps from the number allowed the people on the contract" do
      listing = on_sale!
      tier = listing.ticket_tiers.first || listing.ticket_tiers.create!(name: "General", price_cents: 2_000, quantity: 40)
      colleague = create(:user, password: password)
      create(:person, user: colleague)
      create(:organization_role, :manager, user: colleague, organization: theirs)
      # None until the organization that sells says how many.
      expect(TicketSalesAccess.comp_allowance(colleague, listing)).to be_nil
      TicketingProfile.for(venue).update!(contract_comps_own: true, contract_comps: true, contract_comps_per_show: 4)
      listing = TicketListing.find(listing.id)
      expect(TicketSalesAccess.comp_allowance(colleague, listing)).to include(contract: true, team_limit: 4, left: 4)
      # The production's own number comes ahead of the box office's.
      ProductionTicketing.for(production).update!(own_comps: true, comps_enabled: true, contract_comps_own: true, contract_comps: true, contract_comps_per_show: 2)
      listing = TicketListing.find(listing.id)
      expect(TicketSalesAccess.comp_allowance(colleague, listing)).to include(team_limit: 2, left: 2)

      sign_in(colleague)
      post set_organization_path(id: theirs.id)
      expect do
        post manage_production_sale_comps_path(their_production, listing), params: { name: "A Friend", quantity: "1", tier_id: tier.id }
      end.to change { listing.tickets.count }.by(1)

      # It is one number for the whole contract's side: the contractor has one left too.
      expect(TicketSalesAccess.comp_allowance(user, TicketListing.find(listing.id))).to include(team_limit: 2, team_given: 1, left: 1)
      get manage_production_sale_path(their_production, listing)
      expect(Nokogiri::HTML(response.body).at_css("[data-comps-box]")&.text.to_s.squish).to match(/For this date\s*2\s*Shared by everyone on the contract.*Issued\s*1.*Left to issue\s*1/)

      # Edit and Remove are there in the organization, for any comp the contract's side issued: the colleague's and the contractor's.
      comp = listing.ticket_orders.find_by!(buyer_name: "A Friend")
      contractors = TicketComps.give!(listing, [ TicketComps::Guest.new(name: "Thea's Guest", email: nil, tier: tier, quantity: 1) ], by: user, email_them: false).sole
      get manage_production_sale_path(their_production, listing)
      expect(response.body).to include("Edit or remove this comp", manage_production_sale_comp_path(their_production, listing, comp.id),
                                       manage_production_sale_comp_path(their_production, listing, contractors.id))
      patch manage_production_sale_comp_path(their_production, listing, comp.id), params: { name: "A Better Friend", email_them: "0" }
      expect(comp.reload.buyer_name).to eq("A Better Friend")
      patch manage_production_sale_comp_path(their_production, listing, contractors.id), params: { name: "Thea's Friend", email_them: "0" }
      expect(contractors.reload.buyer_name).to eq("Thea's Friend")
      # Never one the selling organization issued itself.
      houses = TicketComps.give!(listing, [ TicketComps::Guest.new(name: "House Guest", email: nil, tier: tier, quantity: 1) ], by: owner, email_them: false).sole
      delete manage_production_sale_comp_path(their_production, listing, houses.id)
      expect(response).to have_http_status(:not_found)
      expect { delete manage_production_sale_comp_path(their_production, listing, comp.id) }.to change { listing.tickets.where(status: Ticket::SOLD_STATUSES).count }.by(-1)
      expect(flash[:notice]).to eq("Removed 1 ticket for A Better Friend. The seat is free again.")

      # Not once the seller stops sharing.
      contract.update!(shares_ticket_sales: false)
      expect(TicketSalesAccess.comp_allowance(colleague, listing)).to be_nil
    end

    it "shows buyers the show's own description on the seller's ticket page, and the seller's again once it chooses its own" do
      listing = on_sale!
      listing.ticket_tiers.create!(name: "General", price_cents: 2_000, quantity: 40) if listing.ticket_tiers.empty?
      production.update!(description: "The venue wrote this.")
      their_production.update!(description: "The show wrote this itself.")
      slug = TicketingProfile.for(venue).slug

      get tickets_event_path(org: slug, event: production.ticket_page_key)
      expect(response).to have_http_status(:ok)
      expect(response.body).to include("The show wrote this itself.")
      expect(response.body).not_to include("The venue wrote this.")

      connection.update!(use_own_images: true)
      get tickets_event_path(org: slug, event: production.ticket_page_key)
      expect(response.body).to include("The venue wrote this.")
    end

    it "shows everyone on the contract what the contractor sees, not only the contractor" do
      on_sale!
      create(:contract_payment, contract: contract, show: contract_show, direction: "outgoing", amount: 250, description: "Their share")
      colleague = create(:user, password: password)
      colleague_person = create(:person, user: colleague, name: "Robin On The Contract")
      # Added to the contract, they are in The Holly Problem as a viewer of
      # its production (ContractLanding.add_viewers!), whose own level is the numbers.
      ContractPerson.create!(contract: contract, person: colleague_person)
      expect(ProductionPermission.find_by!(user: colleague, production: their_production).role).to eq("viewer")
      expect(LinkedTicketSales.level_for(colleague, followed)).to eq(:full)

      sign_in(colleague)
      post set_organization_path(id: theirs.id)
      get manage_production_sales_path(their_production)
      expect(response).to have_http_status(:ok)
      expect(response.body).to include("What the contract pays").and include("$250.00")
    end

    it "moves the ticket numbers off My for someone who runs the organization, and for a person on the contract" do
      listing = on_sale!
      sign_in(user)
      # Their only contract lives in The Holly Problem: My Contracts opens its Contracts.
      get my_contracts_path
      expect(response).to redirect_to(manage_contracts_with_you_path)
      follow_redirect!
      expect(response).to have_http_status(:ok)
      get manage_contract_with_you_path(contract)
      # The date's numbers open the organization's own sales page, not a My page.
      expect(response.body).not_to include(my_show_tickets_path(contract_show))
      expect(response.body).to include(manage_production_sale_path(their_production, listing))
      get manage_production_sale_path(their_production, listing)
      expect(response).to have_http_status(:ok)

      # Another contract that lives nowhere (it finished before contracts had
      # homes) has its card in the organization too: My Contracts stays gone.
      create(:contract, :completed, organization: venue, production: production, contractor: contractor,
                                    contractor_name: contractor.name, contractor_email: contractor.email)
      get my_contracts_path
      expect(response).to redirect_to(manage_contracts_with_you_path)
      follow_redirect!
      expect(response.body.scan("data-contract-row=").size).to eq(2)

      # Someone on the contract who doesn't run The Holly Problem reads it
      # there too, as a viewer (Tim, 2026-12-04): the date's chip opens the
      # organization's sales page.
      colleague = create(:user, password: password)
      ContractPerson.create!(contract: contract, person: create(:person, user: colleague))
      get signout_path
      sign_in(colleague)
      get my_contracts_path
      expect(response).to redirect_to(manage_contracts_with_you_path)
      follow_redirect!
      get manage_contract_with_you_path(contract)
      expect(response).to have_http_status(:ok)
      expect(response.body).not_to include(my_show_tickets_path(contract_show))
      expect(response.body).to include(manage_production_sale_path(their_production, listing))
    end

    it "lets the contractor send the other organization's payments into the balance, and tells both sides where they go" do
      sign_in(user)
      get manage_connections_path
      expect(response.body).to include("Where Stars and Garters&#39; payments are sent").and include("To you")
        .and include("Your bank continues to be paid as it is currently.").and include("whatever the contract pays")

      patch manage_connection_pay_to_path(connection), params: { pay_to: "balance" }
      expect(connection.reload.pay_into_balance).to be(true)
      follow_redirect!
      expect(response.body).to include("payments for this contract will go into The Holly Problem&#39;s balance").and include('data-pay-to="balance"')

      # The paying organization's contract page says so, and so does its payout run.
      create(:contract_payment, contract: contract, show: contract_show, direction: "outgoing", amount: 300, description: "Their fee")
      # ...and My Contracts doesn't ask for a bank for a contract that pays into the balance.
      get my_contracts_path
      expect(response.body).not_to include("Connect a bank account for your contract payments")
      get signout_path
      sign_in(owner)
      post set_organization_path(id: venue.id)
      get manage_contract_path(contract)
      expect(response.body).to include("Where your payments to #{contractor.name} go").and include("Into The Holly Problem&#39;s CocoScout balance")
      # Adding it to the run says where it goes, and says nothing of a bank they haven't connected (dev walk, 2026-11-17).
      expect(response.body).to include("When the run pays, it goes into The Holly Problem&#39;s CocoScout balance, with no bank transfer.")
      expect(response.body).not_to include("hasn&#39;t connected a bank yet")

      batch = ContractorPayoutRunService.add_contract_payment!(contract.contract_payments.last, added_by: owner).batch
      get manage_payout_batch_path(batch)
      expect(response).to have_http_status(:ok)
      expect(response.body).to include("data-into-balance").and include("The Holly Problem")
      # The run's own words don't promise a bank transfer for it.
      expect(response.body).to include("1 payee · ready, fund the run to pay").and include("nobody is waiting on a bank")
      expect(response.body).not_to include("bank connected, fund the run to pay", "straight to each payee&#39;s connected bank.</p>")
    end

    it "shows one card for a contract on Connections, however many times it was connected" do
      elsewhere = create(:organization, owner: user, name: "Another Company")
      ContractConnections.move!(contract: contract, user: user, organization: elsewhere, new_production_name: "The Holly Problem")
      ContractConnections.move!(contract: contract, user: user, organization: theirs, production: their_production)
      expect(ContractConnection.where(contract: contract).count).to eq(3)

      sign_in(user)
      post set_organization_path(id: theirs.id)
      get manage_connections_path
      expect(response.body.scan("Contract for #{production.name}").size).to eq(1)
      expect(response.body).to include("Connected")
    end

    it "keeps the choice the contractor's: another manager of the organization can read it and not change it" do
      colleague = create(:user, password: password)
      create(:person, user: colleague)
      create(:organization_role, :manager, user: colleague, organization: theirs)
      sign_in(colleague)
      post set_organization_path(id: theirs.id)

      get manage_connections_path
      expect(response.body).to include("Where Stars and Garters&#39; payments are sent")
      expect(response.body).not_to include("Your bank continues to be paid as it is currently.")
      patch manage_connection_pay_to_path(connection), params: { pay_to: "balance" }
      expect(connection.reload.pay_into_balance).to be(false)
    end

    it "lets the organization tick who is notified as tickets sell, and each person switch theirs off" do
      listing = on_sale!
      sign_in(user)
      get manage_connections_path
      expect(response.body).to include("Who is notified when a ticket sells").and include("Thea Example").and include("It never names the buyer")

      patch manage_connection_notify_path(connection), params: { user_ids: [ user.id ] }
      watcher = connection.watchers.sole
      expect(watcher).to have_attributes(user: user, muted_at: nil)

      # The sale's own job tells them, through the connection.
      tier = listing.ticket_tiers.first || listing.ticket_tiers.create!(name: "General", price_cents: 2_000, quantity: 40)
      order = TicketCheckout.start!(listing: listing, quantities: { tier.id.to_s => "1" })
      order.update!(buyer_name: "Dana Whitfield", buyer_email: "dana@example.com")
      TicketOrderSettlement.settle!(order, payment_intent_id: "pi_linked", charge_id: "ch_linked")
      expect { TicketingAfterSaleJob.perform_now(order.id) }.to change { user.notifications.where(kind: "linked_ticket_sale").count }.by(1)

      # Their own switch, in their account.
      get account_notifications_path
      expect(response.body).to include("Ticket sales shared with you").and include("The Holly Problem at Stars and Garters")
      patch account_notifications_path, params: { linked_sales: { watcher.id => "0" } }
      expect(watcher.reload.muted_at).to be_present
      expect { TicketingAfterSaleJob.perform_now(order.id) }.not_to change { user.notifications.where(kind: "linked_ticket_sale").count }
      patch account_notifications_path, params: { linked_sales: { watcher.id => "1" } }
      expect(watcher.reload.muted_at).to be_nil
    end

    it "says where a coming date is booked on the production page, and doesn't ask where its tickets are sold" do
      sign_in(user)
      get manage_production_path(their_production)

      expect(response).to have_http_status(:ok)
      expect(response.body).to include("Booked at Stars and Garters")
      expect(response.body).not_to include("Where people get tickets isn&#39;t set")
    end

    it "puts them first on Ticketing, with no push to open a box office" do
      on_sale!
      sign_in(user)
      get manage_ticketing_path

      expect(response.body).to include("Sold by Stars and Garters").and include("Your own box office is closed")
      expect(response.body).not_to include("Your box office isn&#39;t open yet")
    end

    it "stops every layer when the other organization stops sharing" do
      on_sale!
      contract.update!(shares_ticket_sales: false)
      sign_in(user)

      get manage_show_path(their_production, followed)
      expect(response.body).not_to include("Tickets at Stars and Garters")
      # Never on to their own Ticketing, to set up a box office for dates they don't sell.
      get manage_production_sales_path(their_production)
      expect(response).to redirect_to(manage_production_path(their_production))
      expect(flash[:notice]).to include("isn't sharing its ticket sales")
    end

    it "shows a cast member the count and the link, and nothing more" do
      on_sale!
      performer = create(:user, password: password)
      performer_person = create(:person, user: performer)
      theirs.people << performer_person unless theirs.people.include?(performer_person)
      their_production.effective_talent_pool.talent_pool_memberships.create!(member: performer_person)
      role = create(:role, production: their_production)
      followed.show_person_role_assignments.create!(role: role, assignable: performer_person)
      followed.update_columns(casting_finalized_at: Time.current)
      sign_in(performer)

      get my_show_path(followed)

      expect(response).to have_http_status(:ok)
      expect(response.body).to include("Sold by Stars and Garters").and include("Tickets sold")
      expect(response.body).not_to include("View ticket sales")

      connection.update!(cast_sales: "nothing")
      get my_show_path(followed)
      expect(response.body).not_to include("Sold by Stars and Garters")
    end

    it "keeps the Connections page and their numbers from anyone outside" do
      outsider = create(:user, password: password)
      create(:person, user: outsider)
      elsewhere = create(:organization, :pro, owner: outsider)
      create(:organization_role, :manager, user: outsider, organization: elsewhere)
      sign_in(outsider)

      patch manage_connection_path(connection), params: { connection: { cast_sales: "nothing" } }
      expect(response).to have_http_status(:not_found)
      expect(connection.reload.cast_sales).to eq("production_cast")
    end
  end
end
