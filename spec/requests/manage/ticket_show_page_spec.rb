# frozen_string_literal: true

require "rails_helper"

# A show's own ticketing page: the numbers, the guest list (searchable, as a
# CSV, and on paper), and giving tickets away.
RSpec.describe "Manage a show's tickets", type: :request do
  include ActiveJob::TestHelper

  let(:password) { "Password123!" }
  let(:superadmin) { create(:user, email_address: "boisvert@gmail.com", password: password) }
  let(:org) { create(:organization, :pro, owner: superadmin) }
  let(:listing) { create(:ticket_listing, organization: org) }
  let!(:general) { listing.ticket_tiers.create!(name: "General", price_cents: 2_000, quantity: 40) }

  before do
    create(:organization_role, :manager, user: superadmin, organization: org)
    post handle_signin_path, params: { email_address: superadmin.email_address, password: password }
    get manage_path
  end

  def buy(count, name)
    order = TicketCheckout.start!(listing: listing, quantities: { general.id.to_s => count.to_s })
    order.update!(buyer_name: name, buyer_email: "#{name.parameterize}@example.com")
    TicketOrderSettlement.settle!(order)
    order.reload
  end

  it "shows the numbers and the guest list, filtered and searched" do
    dana = buy(2, "Dana Scully")
    buy(1, "Fox Mulder")
    TicketDoor.new(listing, superadmin).check_in(dana.tickets.first.code)

    get manage_ticket_listing_path(listing)
    expect(response).to have_http_status(:ok)
    expect(response.body).to include("3 of 40", "$60.00", "By ticket type", "Guest list", "Dana Scully", "Fox Mulder", "1 of 2 checked in")
    # By ticket type: what it's listed at, then sold, comped, remaining.
    expect(response.body).to include(">Price</th>", ">Listed</th>", ">Sold</th>", ">Comps</th>", ">Remaining</th>", "$20.00 · 40 listed · 3 sold · 37 remaining")
    expect(response.body).not_to include("In checkout")

    get manage_ticket_listing_path(listing, guests: "in")
    expect(response.body).to include("Dana Scully")
    expect(response.body).not_to include("Fox Mulder")

    get manage_ticket_listing_path(listing, q: "fox")
    expect(response.body).to include("Fox Mulder")
    expect(response.body).not_to include("Dana Scully")
  end

  # Five $20 tickets at $96.28 read as a mistake (Tim, 2026-11-15): the two
  # sold for cash hold their tax inside the $20, so the tile says so.
  it "says what came off Ticket sales here when cash holds its tax inside the price" do
    TicketTaxSetting.save!(org, name: "Sales tax", percent: "10.25", mode: "added")
    TicketingProfile.for(org).update!(cash_tax: "included")
    listing.show.update!(date_and_time: 2.hours.from_now)
    buy(3, "Dana Scully")
    TicketDoor.new(listing, superadmin).sell({ general.id.to_s => "2" }, kind: "cash")

    get manage_ticket_listing_path(listing)
    expect(response.body).to include("$96.28", "$9.87 tax to pay", "$100.00 at ticket prices, less $3.72 tax inside the cash prices")
  end

  it "says nothing more under Ticket sales here when no tax is inside a price" do
    TicketTaxSetting.save!(org, name: "Sales tax", percent: "10.25", mode: "added")
    buy(2, "Dana Scully")

    get manage_ticket_listing_path(listing)
    expect(response.body).to include("$40.00", "$4.10 tax to pay")
    expect(response.body).not_to include("at ticket prices, less")
  end

  it "downloads the guest list and prints a door list by last name" do
    buy(2, "Dana Scully")
    buy(1, "Fox Mulder")

    get manage_ticket_listing_guests_path(listing, format: :csv)
    expect(response.media_type).to eq("text/csv")
    lines = response.body.lines.map(&:strip)
    expect(lines.first).to start_with("Name,Email,Phone,Order,Tickets")
    expect(lines).to include(a_string_starting_with("Dana Scully,dana-scully@example.com,,"))

    get manage_ticket_listing_door_list_path(listing)
    expect(response.body).to include("Door list", "3 tickets")
    expect(response.body.index("Fox Mulder")).to be < response.body.index("Dana Scully")
  end

  # Tim (2026-10-09): one 4-pack is four tickets, counted once.
  it "counts a bundle's tickets once: in its type's row, the bundle under it" do
    pack = listing.ticket_tiers.create!(name: "4-pack", price_cents: 7_000, admits: 4, bundle_of: general, position: 1)
    order = TicketCheckout.start!(listing: listing, quantities: { pack.id.to_s => "1" })
    order.update!(buyer_name: "Dana Scully", buyer_email: "dana@example.com")
    TicketOrderSettlement.settle!(order, payment_intent_id: "pi_pack")

    get manage_ticket_listing_path(listing)
    body = response.body
    expect(body).to include("incl. 4 in bundles", "incl. $70 in bundles", "4 tickets, counted above", "counted above</td>", "$20.00 · 40 listed · 4 sold")
    expect(body).not_to include("$140.00") # never the 4-pack's money twice
  end

  # Tim (2026-10-02): one person at a time, no pasted list. Tim (2026-10-06):
  # the form is a modal behind the Comps tile, not its own page.
  it "gives tickets away one person at a time, from the Comps tile, and says so" do
    get manage_ticket_listing_path(listing)
    expect(response.body).to include('data-modal-id="comps-modal"', 'id="comps-modal"', 'name="name"', 'name="quantity"')
    expect(response.body).not_to include("One person per line")
    # One ticket type: said, not chosen. Emailing is off until switched on
    # (Tim, 2026-10-17); on, it asks for their email, and needs it.
    expect(response.body).to include(%(type="hidden" name="tier_id" id="comp_tier_id" value="#{general.id}"), "General ($20.00) · 40 left",
                                     "Email them their tickets", 'name="email_them"')
    expect(response.body).not_to match(/id="comp_email_them"[^>]*checked/)
    expect(response.body).to match(/id="comp_email"[^>]*required="required"/)
    expect(response.body).not_to include('<select name="tier_id"')
    listing.ticket_tiers.create!(name: "VIP", price_cents: 3_500, quantity: 10)
    get manage_ticket_listing_path(listing)
    expect(response.body).to include('<select name="tier_id" id="comp_tier_id"')
    get manage_new_ticket_listing_comps_path(listing)
    expect(response).to redirect_to(manage_ticket_listing_path(listing, anchor: "guests"))

    expect {
      post manage_ticket_listing_comps_path(listing),
           params: { name: "Walter Skinner", email: "walter@example.com", quantity: "2", tier_id: general.id, note: "Press", email_them: "1" }
    }.to have_enqueued_job(TicketOrderConfirmationJob).once
    expect(response).to redirect_to(manage_ticket_listing_path(listing, anchor: "guests"))
    expect(flash[:notice]).to start_with("Issued 2 tickets to Walter Skinner.")

    expect {
      post manage_ticket_listing_comps_path(listing), params: { name: "Monica Reyes", quantity: "1", tier_id: general.id, email_them: "0" }
    }.not_to have_enqueued_job(TicketOrderConfirmationJob) # handed over in person

    # Email them, with nowhere to send: refused, nothing given.
    expect {
      post manage_ticket_listing_comps_path(listing), params: { name: "No Address", quantity: "1", tier_id: general.id, email_them: "1", email: "" }
    }.not_to change { listing.ticket_orders.where(channel: "comp").count }
    expect(flash[:alert]).to eq("Add their email to send their tickets, or switch off Email them their tickets.")
    get manage_ticket_listing_path(listing, guests: "comps")
    expect(response.body).to include("Walter Skinner", "Monica Reyes", "Comp")

    post manage_ticket_listing_comps_path(listing), params: { name: "Too Many", quantity: "50", tier_id: general.id }
    expect(response).to redirect_to(manage_ticket_listing_path(listing, anchor: "guests"))
    expect(flash[:alert]).to match(/\AGeneral has only \d+ seats? left\.\z/)
  end

  it "goes back where it came from after a status change" do
    post manage_ticket_listing_status_path(listing, status: "paused"), headers: { "HTTP_REFERER" => manage_ticket_listing_url(listing) }
    expect(response).to redirect_to(manage_ticket_listing_url(listing))
    expect(listing.reload.status).to eq("paused")
  end

  # A few things beside the page (Tim, 2026-12-13): Work the door at the
  # top, black, only while check-in is open; Orders; Settings last.
  it "lists Orders and Settings beside the page, with Work the door on top only while check-in is open" do
    side = -> { Nokogiri::HTML(response.body).at_css("aside > div").css("a").map { |a| a.text.squish } }

    get manage_ticket_listing_path(listing)
    expect(side.call.first).to start_with("Orders")
    expect(side.call.last).to start_with("Settings")
    expect(side.call.join(" ")).not_to include("Work the door", "Group sales", "Visibility", "Cancel or move")

    travel_to(listing.show.date_and_time - 1.hour) do
      get manage_ticket_listing_path(listing)
      expect(side.call.first).to start_with("Work the door")
      door = Nokogiri::HTML(response.body).at_css("aside a[href='#{door_path(listing)}']")
      expect(door["class"]).to include("bg-gray-900")
    end
  end

  # The page has no Money box: Ticket sales here says what the organization
  # keeps and when it stops being held for the show (Tim, 2026-12-13).
  it "says under Ticket sales here when the money is theirs, and has no Money box" do
    buy(2, "Dana Scully")
    tile = -> { Nokogiri::HTML(response.body).css("div").find { |d| d.text.squish.start_with?("Ticket sales here") && d.text.squish.length < 200 }.text.squish }
    day_after = (listing.show.date_and_time.to_date + 1).strftime("%B %-d")

    get manage_ticket_listing_path(listing)
    expect(tile.call).to match(/Yours on #{day_after}: \$\d+\.\d\d after fees/)
    expect(response.body).not_to include("Held for this show", "Your balance")

    listing.update!(released_at: Time.current)
    get manage_ticket_listing_path(listing)
    expect(tile.call).to match(/You keep \$\d+\.\d\d after fees/)

    listing.update!(released_at: nil)
    listing.show.update!(canceled: true)
    get manage_ticket_listing_path(listing)
    expect(tile.call).to include("Canceled, so it goes back to its buyers")
  end

  # Orders for one show say which show, as Ticketing's home draws it
  # (Tim, 2026-12-13).
  it "puts the show's row at the top of its orders" do
    buy(2, "Dana Scully")
    get manage_ticket_orders_path(listing_id: listing.id)
    row = Nokogiri::HTML(response.body).at_css("[data-orders-show]")
    expect(row.text).to include(listing.display_title, "2 of 40 sold")
    expect(row.at_css("a[href='#{manage_ticket_listing_path(listing)}']")).to be_present

    get manage_ticket_orders_path
    expect(response.body).not_to include("data-orders-show")
  end
end
