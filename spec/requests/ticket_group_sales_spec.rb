# frozen_string_literal: true

require "rails_helper"

# Group sales (advanced ticketing plan §3, V1.4 step 3): a block of seats
# held for a group on an invoice, tickets when it's paid, the seats back on
# sale when it isn't paid in time.
RSpec.describe "Ticket group sales", type: :request do
  include ActiveJob::TestHelper

  let(:password) { "Password123!" }
  let(:owner) { create(:user, password: password) }
  let(:org) { create(:organization, :pro, name: "Stars & Garters", owner: owner) }
  let!(:role) { create(:organization_role, :manager, user: owner, organization: org) }
  let!(:profile) { TicketingProfile.for(org).tap { |p| p.update!(enabled: true, slug: "starsandgarters") } }
  let(:production) { create(:production, organization: org, name: "Boylesque") }
  let!(:setup) { ProductionTicketing.create!(production: production, organization: org, enabled: true) }
  let(:listing) { TicketListing.create!(show: create(:show, production: production, date_and_time: 30.days.from_now.change(hour: 19)), status: "on_sale") }
  let!(:general) { listing.ticket_tiers.create!(name: "General", price_cents: 2_500, quantity: 50) }

  before do
    allow(Stripe::PaymentIntent).to receive(:retrieve).and_return(double("intent", latest_charge: double("charge", balance_transaction: double("txn", fee: 300))))
    post handle_signin_path, params: { email_address: owner.email_address, password: password }
    get manage_path
  end

  def book(seats: 20, comps: 2, price: "20.00", due_on: Date.current + 10, release_on: Date.current + 14, on: listing, tier: general, name: "Lincoln Park High School", send_invoice: nil)
    post manage_ticket_listing_groups_path(on), params: { send_invoice: send_invoice, ticket_group_booking: {
      name: name, contact_name: "Dana Teacher", contact_email: "dana@lphs.test", contact_phone: "312-555-0100",
      seat_count: seats, comp_count: comps, ticket_tier_id: tier.id, price: price, due_on: due_on.iso8601, release_on: release_on.iso8601, notes: "Bus arrives 6:30"
    } }.compact
    TicketGroupBooking.order(:id).last
  end

  def pay_online(invoice)
    InvoiceCollection.settle!(invoice, double("session", id: "cs_group_#{invoice.id}", payment_intent: "pi_group", amount_total: invoice.unpaid_cents))
  end

  it "holds the seats on an invoice, tells the leader, and keeps the block out of sale" do
    get manage_new_ticket_listing_group_path(listing)
    expect(response.body).to include("Hold seats for a group", "Group rate per seat", "Seats held until", "Email the invoice to the leader now")

    booking = nil
    perform_enqueued_jobs { booking = book }
    expect(response).to redirect_to(manage_ticket_listing_group_path(listing, booking))
    expect(booking).to have_attributes(status: "booked", seat_count: 20, comp_count: 2, price_cents: 2_000, organization_id: org.id)
    expect(booking.quantity_hold).to have_attributes(quantity: 22, ticket_tier_id: general.id, released_at: nil)
    expect(listing.inventory.remaining).to eq(28)
    expect(listing.inventory.remaining(tier: general)).to eq(28)
    expect(listing.inventory.fits?({ general => 29 })).to be(false)

    invoice = booking.invoice
    expect(invoice).to have_attributes(status: "open", total_cents: 40_000, category_key: "tickets", bill_to_name: "Lincoln Park High School", bill_to_email: "dana@lphs.test", show_id: listing.show_id, pay_by_bank: true)
    expect(invoice.invoice_lines.map(&:description)).to eq([ "20 seats, Boylesque, #{listing.show.date_and_time.strftime('%A, %B %-d, %Y at %-l:%M %p')}", "2 chaperone seats, no charge" ])
    expect(ChartOfAccounts.account(org, :owed_to_you).natural_balance_cents).to eq(40_000)

    mail = ActionMailer::Base.deliveries.last
    expect(mail.to).to eq([ "dana@lphs.test" ])
    expect(mail.subject).to eq("22 seats held for Lincoln Park High School: Boylesque, #{listing.show.date_and_time.strftime('%A, %B %-d')}")
    expect(mail.body.encoded).to include(tickets_group_path(token: booking.token), "$400.00")

    follow_redirect!
    expect(invoice.reload).to have_attributes(sent_count: 1)
    expect(booking.reload.stage).to eq(:invoiced)
    expect(response.body).to include("Lincoln Park High School", "Seats held", "Invoice sent", "Payment due", "Seats let go if unpaid", "When paid", "The show",
                                     "20 seats at $20.00 per seat", "2 chaperones at no charge", "22 seats of the date&#39;s 50, held by count",
                                     "Issue the tickets now", "Let the seats go", "Send a reminder", "Record a payment", invoice.display_number, "$400.00 owed")
    # A date's groups are the board, narrowed to the date.
    get manage_ticket_listing_groups_path(listing)
    expect(response).to redirect_to(manage_ticket_group_sales_path(date: listing.id))
    follow_redirect!
    expect(response.body).to include("Lincoln Park High School", "20 seats and 2 chaperones", "Only Boylesque", manage_new_ticket_listing_group_path(listing))
  end

  it "won't hold more than the seats left" do
    book(seats: 60, comps: 0)
    expect(response).to have_http_status(:unprocessable_entity)
    expect(response.body).to include("Only 50 seats of that type are left")
    expect(TicketGroupBooking.count).to eq(0)
  end

  it "turns the paid invoice into tickets with the leader's names, and takes 50¢ a paid seat when paid through our pay page" do
    booking = book
    get tickets_group_path(token: booking.token)
    expect(response).to have_http_status(:ok)
    expect(response.body).to include("22 seats are held for you", "Pay $400.00", "Who's coming", pay_invoice_path(token: booking.invoice.payment_token!))

    patch tickets_group_names_path(token: booking.token), params: { names: "Avery Smith\nBlake Jones\n\nCasey Lee" }
    expect(booking.reload.names_list).to eq([ "Avery Smith", "Blake Jones", "Casey Lee" ])

    perform_enqueued_jobs { expect(pay_online(booking.invoice)).to be(true) }
    booking.reload
    expect(booking.status).to eq("ticketed")
    expect(booking.quantity_hold.released_at).to be_present
    order = booking.ticket_order
    expect(order).to have_attributes(channel: "group", money_path: "external", status: "paid", buyer_name: "Lincoln Park High School", buyer_email: "dana@lphs.test")
    expect(order.tickets.count).to eq(22)
    expect(order.tickets.order(:id).limit(3).pluck(:holder_name)).to eq([ "Avery Smith", "Blake Jones", "Casey Lee" ])
    expect(order.tickets.where(discount_cents: 2_000).count).to eq(2)
    expect(order.platform_fee_cents).to eq(0)
    expect(listing.inventory.remaining).to eq(28)
    expect(listing.inventory.sold).to eq(22)

    # The invoice is the money; the fee is the balance's only other move.
    expect(booking.invoice.reload).to be_paid
    expect(OrgCashEntry.where(organization: org).pluck(:entry_type, :amount_cents)).to contain_exactly([ "invoice_payment", 39_700 ], [ "ticket_sale", -1_000 ])
    expect(CocoScoutLedgerEntry.where(source: booking).pluck(:entry_type, :amount_cents)).to eq([ [ "ticket_fee", 1_000 ] ])
    expect(ChartOfAccounts.account(org, :owed_to_you).natural_balance_cents).to eq(0)
    # Our 50¢ a seat, plus the card fee the invoice payment booked.
    expect(ChartOfAccounts.account(org, :ticketing_fees).natural_balance_cents).to eq(1_300)
    expect(BooksReconciliation.check(org)).to eq([])

    ready = ActionMailer::Base.deliveries.find { |m| m.subject.start_with?("Your tickets for Boylesque") }
    expect(ready).to be_present
    get tickets_group_path(token: booking.token)
    expect(response.body).to include("Your tickets are ready", "All tickets, one PDF", tickets_order_pdf_path(token: order.token, format: :pdf))

    # Names can still change once the tickets exist.
    patch tickets_group_names_path(token: booking.token), params: { names: "Zed First" }
    expect(order.tickets.order(:id).first.reload.holder_name).to eq("Zed First")
  end

  it "takes the whole fee when any payment was made online, whichever payment finishes the invoice" do
    booking = book
    booking.invoice.receive!(amount_cents: 30_000, on: Date.current, via: "online")
    expect(OrgCashEntry.where(source: booking, entry_type: "ticket_sale")).to be_empty
    booking.invoice.reload.receive!(amount_cents: 10_000, on: Date.current, via: "check", by: owner)
    expect(booking.invoice.reload).to be_paid
    expect(booking.reload.status).to eq("ticketed")
    expect(OrgCashEntry.where(source: booking, entry_type: "ticket_sale").pluck(:amount_cents)).to eq([ -1_000 ])
  end

  it "takes no fee on a check, and a trusted group can have its tickets before paying" do
    booking = book
    post manage_issue_ticket_listing_group_path(listing, booking)
    expect(booking.reload.status).to eq("ticketed")
    expect(booking.invoice).to be_open
    expect(booking.ticket_order.tickets.count).to eq(22)

    post manage_payments_money_invoice_path(booking.invoice), params: { amount: "400.00", via: "check", reference: "1042" }
    expect(booking.invoice.reload).to be_paid
    expect(booking.reload.ticket_order.tickets.count).to eq(22)
    expect(OrgCashEntry.where(organization: org, entry_type: "ticket_sale")).to be_empty
    expect(BooksReconciliation.check(org)).to eq([])
  end

  it "warns the leader, then releases the seats and cancels the invoice when the clock runs out" do
    booking = book(due_on: Date.current + 1, release_on: Date.current + 2)
    perform_enqueued_jobs { GroupHoldReleaseJob.perform_now }
    expect(booking.reload.warned_at).to be_present
    expect(booking.status).to eq("booked")
    warning = ActionMailer::Base.deliveries.last
    expect(warning.subject).to include("go back on sale")

    travel_to(Date.current + 3) do
      perform_enqueued_jobs { GroupHoldReleaseJob.perform_now }
    end
    booking.reload
    expect(booking.status).to eq("released")
    expect(booking.quantity_hold.released_at).to be_present
    expect(booking.invoice.reload).to be_void
    expect(listing.inventory.remaining).to eq(50)
    expect(ChartOfAccounts.account(org, :owed_to_you).natural_balance_cents).to eq(0)
    expect(ActionMailer::Base.deliveries.last.subject).to eq("The seats held for Lincoln Park High School were released")
    get tickets_group_path(token: booking.token)
    expect(response.body).to include("These seats were released")
  end

  it "keeps the seats of a group that has paid part of its invoice, with no warning and no release" do
    booking = book(due_on: Date.current + 1, release_on: Date.current + 2)
    booking.invoice.receive!(amount_cents: 10_000, on: Date.current, via: "check", by: owner)
    expect(booking.reload.part_paid?).to be(true)

    travel_to(Date.current + 3) do
      expect { perform_enqueued_jobs { GroupHoldReleaseJob.perform_now } }.not_to change { ActionMailer::Base.deliveries.size }
    end
    booking.reload
    expect([ booking.status, booking.warned_at, booking.quantity_hold.released_at ]).to eq([ "booked", nil, nil ])
    expect(booking.invoice.reload).to be_open

    get manage_ticket_group_sales_path
    expect(response.body).to include("the seats stay held until you let them go")
  end

  it "lets the box office release a block by hand, and cancelling its invoice does the same" do
    first = book
    second = book
    post manage_release_ticket_listing_group_path(listing, first)
    expect(first.reload.status).to eq("canceled")
    expect(first.invoice.reload).to be_void
    expect(listing.inventory.remaining).to eq(28)

    post manage_void_money_invoice_path(second.invoice), params: { reason: "They changed their minds" }
    expect(second.reload.status).to eq("canceled")
    expect(listing.inventory.remaining).to eq(50)
  end

  describe "the board" do
    it "moves a group across as its invoice is sent and paid, and keeps one whose seats were let go in the list" do
      booking = nil
      perform_enqueued_jobs { booking = book(send_invoice: "0") }
      expect(ActionMailer::Base.deliveries).to be_empty
      expect(booking.invoice).to have_attributes(status: "open", sent_count: 0)
      expect(booking.stage).to eq(:held)
      follow_redirect!
      expect(response.body).to include("Nothing was emailed", "Not sent yet", "Send the invoice")

      get manage_ticket_group_sales_path
      board = Nokogiri::HTML(response.body)
      expect(response.body).to include("Group sales", "22 seats</span> held for groups", "$400.00</span> invoiced and not yet paid", manage_ticket_programs_path)
      expect(board.at_css("[data-stage='held']").text).to include("Lincoln Park High School", "Boylesque", "20 seats and 2 chaperones", "$400.00", "Seats let go on", "Send the invoice")
      expect(board.at_css("[data-stage='invoiced']").text).to include("None.")

      perform_enqueued_jobs { post manage_send_ticket_listing_group_path(listing, booking) }
      expect(ActionMailer::Base.deliveries.last.subject).to start_with("22 seats held for Lincoln Park High School")
      expect(booking.invoice.reload.sent_count).to eq(1)
      perform_enqueued_jobs { post manage_send_ticket_listing_group_path(listing, booking) }
      expect(booking.invoice.reload.sent_count).to eq(2)
      get manage_ticket_group_sales_path
      expect(Nokogiri::HTML(response.body).at_css("[data-stage='invoiced']").text).to include("Lincoln Park High School", "Due ", "reminded once", "seats let go on")

      # A check recorded on the group's page pays it, and the tickets go out.
      post manage_payment_ticket_listing_group_path(listing, booking), params: { amount: "400.00", via: "check", reference: "1042", on: Date.current.iso8601 }
      expect(response).to redirect_to(manage_ticket_listing_group_path(listing, booking))
      expect(booking.reload).to have_attributes(status: "ticketed", stage: :paid)
      expect(OrgCashEntry.where(organization: org, entry_type: "ticket_sale")).to be_empty
      follow_redirect!
      expect(response.body).to include("Paid in full", "Tickets issued", "The order")

      gone = book(name: "Northside Seniors Club", seats: 10, comps: 0)
      post manage_release_ticket_listing_group_path(listing, gone)
      expect(response).to redirect_to(manage_ticket_group_sales_path)
      get manage_ticket_group_sales_path
      board = Nokogiri::HTML(response.body)
      expect(board.at_css("[data-stage='paid']").text).to include("Lincoln Park High School", "0 of 22 names")
      expect(board.at_css("[data-group-board]").text).not_to include("Northside Seniors Club")
      expect(response.body).to include("1 group whose seats were let go is in the list")
      get manage_ticket_group_sales_path(view: "list")
      expect(response.body).to include("Northside Seniors Club", "Called off", "Lincoln Park High School", "Paid")

      # The page for everything sold around the tickets leads here.
      get manage_ticket_programs_path
      expect(response.body).to include("Every group", manage_ticket_group_sales_path)
    end

    it "changes a block while it is held: the dates on the same invoice, the seats and rate on a new one" do
      booking = nil
      perform_enqueued_jobs { booking = book }
      first = booking.invoice
      perform_enqueued_jobs do
        patch manage_ticket_listing_group_path(listing, booking), params: { ticket_group_booking: { seat_count: 20, comp_count: 2, price: "20.00", due_on: (Date.current + 12).iso8601, release_on: (Date.current + 16).iso8601 } }
      end
      expect(booking.reload).to have_attributes(invoice_id: first.id, due_on: Date.current + 12, release_on: Date.current + 16, status: "booked")
      expect(first.reload).to have_attributes(due_on: Date.current + 12, status: "open")
      expect(ActionMailer::Base.deliveries.last.subject).to start_with("Your group booking changed")

      perform_enqueued_jobs do
        patch manage_ticket_listing_group_path(listing, booking), params: { ticket_group_booking: { seat_count: 24, comp_count: 3, price: "18.00", due_on: (Date.current + 12).iso8601, release_on: (Date.current + 16).iso8601 } }
      end
      booking.reload
      expect(booking).to have_attributes(status: "booked", seat_count: 24, comp_count: 3, price_cents: 1_800)
      expect(booking.quantity_hold).to have_attributes(quantity: 27, released_at: nil)
      expect(listing.inventory.remaining).to eq(23)
      expect(first.reload).to be_void
      expect(booking.invoice).to have_attributes(status: "open", total_cents: 43_200, sent_count: 1)
      expect(booking.invoice.id).not_to eq(first.id)
      expect(ChartOfAccounts.account(org, :owed_to_you).natural_balance_cents).to eq(43_200)
      expect(ActionMailer::Base.deliveries.last.body.encoded).to include("27 seats", "$432.00")

      # More than the date has left does not fit.
      patch manage_ticket_listing_group_path(listing, booking), params: { ticket_group_booking: { seat_count: 60, comp_count: 0, price: "18.00", due_on: (Date.current + 12).iso8601, release_on: (Date.current + 16).iso8601 } }
      expect(flash[:alert]).to include("so the block doesn't fit")
      expect(booking.reload.seat_count).to eq(24)

      # Once money has come in, the seats and rate stay.
      booking.invoice.receive!(on: Date.current, amount_cents: 10_000, via: "check")
      patch manage_ticket_listing_group_path(listing, booking), params: { ticket_group_booking: { seat_count: 30, comp_count: 3, price: "18.00", due_on: (Date.current + 13).iso8601, release_on: (Date.current + 16).iso8601 } }
      expect(booking.reload).to have_attributes(seat_count: 24, due_on: Date.current + 13)
    end
  end

  # Hold seats for a group chooses the production first, then its date
  # (Tim, 2026-12-13: one list of every date "is not sustainable"). The
  # window loads the steps when it opens.
  describe "choosing the date" do
    let(:other) { create(:production, organization: org, name: "Our Town") }
    let!(:other_listing) { TicketListing.create!(show: create(:show, production: other, date_and_time: 10.days.from_now.change(hour: 20)), status: "on_sale") }
    let(:in_window) { { "Turbo-Frame" => "group-new-date" } }

    it "starts with the productions, soonest first, then lists the chosen one's dates, each opening its group form" do
      gone = TicketListing.create!(show: create(:show, production: production, date_and_time: 40.days.from_now.change(hour: 19)), status: "canceled")
      past = TicketListing.create!(show: create(:show, production: production, date_and_time: 2.days.ago), status: "on_sale")

      get manage_ticket_group_sales_path
      window = Nokogiri::HTML(response.body).at_css("#group-new turbo-frame#group-new-date")
      expect(window["src"]).to eq(manage_ticket_group_sales_choose_date_path)
      expect(window["loading"]).to eq("lazy")
      expect(response.body).not_to include(manage_new_ticket_listing_group_path(listing))

      get manage_ticket_group_sales_choose_date_path, headers: in_window
      step = Nokogiri::HTML(response.body).at_css("turbo-frame#group-new-date [data-group-new-step='production']")
      expect(step.css("a").map { |a| a.css("span span").map { |span| span.text.squish } }).to eq([
        [ "Our Town", "Next on #{other_listing.show.date_and_time.strftime('%A, %B %-d')} at 8:00 PM" ],
        [ "Boylesque", "Next on #{listing.show.date_and_time.strftime('%A, %B %-d')} at 7:00 PM" ]
      ])
      expect(step.at_css("a")["href"]).to eq(manage_ticket_group_sales_choose_date_path(production_id: other.id))

      get manage_ticket_group_sales_choose_date_path(production_id: production.id), headers: in_window
      step = Nokogiri::HTML(response.body).at_css("turbo-frame#group-new-date [data-group-new-step='date']")
      expect(step.text).to include("Boylesque", "Which date is the group coming to?", "Choose another production", listing.show.date_and_time.strftime("%A, %B %-d"))
      dates = step.css("a[data-turbo-frame='_top']").map { |a| a["href"] }
      expect(dates).to eq([ manage_new_ticket_listing_group_path(listing) ])
      expect(dates).not_to include(manage_new_ticket_listing_group_path(gone), manage_new_ticket_listing_group_path(past))
    end

    it "goes straight to the dates when only one production has any" do
      other_listing.update!(status: "closed")
      get manage_ticket_group_sales_choose_date_path, headers: in_window
      step = Nokogiri::HTML(response.body).at_css("[data-group-new-step='date']")
      expect(step.text).to include("Boylesque")
      expect(step.text).not_to include("Choose another production")
    end

    it "sends the step's own address, opened outside the window, to the page" do
      get manage_ticket_group_sales_choose_date_path
      expect(response).to redirect_to(manage_ticket_group_sales_path)
    end

    it "says so when there is no date on sale" do
      [ listing, other_listing ].each { |date| date.update!(status: "closed") }
      get manage_ticket_group_sales_choose_date_path, headers: in_window
      expect(response.body).to include("There is no upcoming date on sale to hold seats on.")
    end
  end

  describe "on a date sold by seat" do
    let!(:location) { create(:location, organization: org, name: "Main Stage") }
    let!(:chart) do
      chart = org.seat_charts.create!(location_space: location.default_room, name: "Main Stage")
      balcony = chart.sections.create!(name: "Balcony", kind: "rows", position: 0)
      balcony.add_rows!(count: 3, per_row: 6, first_row: "A", first_number: 1)
      chart.relayout!
      chart.update!(status: "active")
      chart
    end
    let(:seated_production) { create(:production, organization: org, name: "The Winter's Tale") }
    let!(:seated_setup) do
      setup = ProductionTicketing.create!(production: seated_production, organization: org, enabled: true)
      tier = setup.ticket_tiers.create!(name: "Balcony", price_cents: 2_800, position: 0)
      tier.zones.create!(seat_section: chart.sections.first, row_labels: %w[A B C])
      setup.update!(seating_mode: "reserved", seat_chart: chart)
      setup
    end
    let(:seated) do
      show = create(:show, production: seated_production, location: location, date_and_time: 30.days.from_now.change(hour: 19))
      ProductionTicketingDates.sync!(seated_setup)
      TicketListing.find_by!(show: show)
    end
    let(:balcony) { seated.ticket_tiers.first }

    it "holds real seats under the group's name, moves the block on the chart, and puts those seats on the tickets" do
      booking = book(on: seated, tier: balcony, seats: 7, comps: 1, price: "18.00")
      expect(booking).to have_attributes(status: "booked", quantity_hold: nil)
      hold = booking.seat_hold
      expect(hold).to have_attributes(kind: "group", name: "Lincoln Park High School", released_at: nil)
      # No row seats eight, so the block is whole rows.
      held = booking.held_seats
      expect(held.size).to eq(8)
      expect(held.map(&:row_label).tally.values.sort).to eq([ 2, 6 ])
      expect(seated.inventory.remaining(tier: balcony)).to eq(10)
      follow_redirect!
      expect(response.body).to include("Balcony, rows", "Move the block")
      get manage_ticket_listing_seats_path(seated)
      expect(response.body).to include("Lincoln Park High School", "The group", manage_ticket_listing_group_path(seated, booking.token))

      # Move the block to row C and two of row B.
      get manage_seats_ticket_listing_group_path(seated, booking)
      expect(response.body).to include("Move the block", "of 8 picked")
      all = Seat.where(seat_section: chart.sections.first).order(:row_label, :number).to_a
      wanted = all.select { |seat| seat.row_label == "C" } + all.select { |seat| seat.row_label == "B" }.first(2)
      post manage_seats_ticket_listing_group_path(seated, booking), params: { seat_ids: wanted.first(5).map(&:id) }
      expect(flash[:alert]).to include("Pick 8 seats")
      post manage_seats_ticket_listing_group_path(seated, booking), params: { seat_ids: wanted.map(&:id) }
      expect(response).to redirect_to(manage_ticket_listing_group_path(seated, booking))
      expect(booking.reload.held_seats.map(&:id)).to match_array(wanted.map(&:id))
      expect(booking.seats_words).to eq("Balcony, rows B and C")

      # Two more seats join it, on a new invoice.
      patch manage_ticket_listing_group_path(seated, booking), params: { ticket_group_booking: { seat_count: 9, comp_count: 1, price: "18.00", due_on: booking.due_on.iso8601, release_on: booking.release_on.iso8601 } }
      expect(booking.reload).to have_attributes(status: "booked", seat_count: 9)
      expect(booking.seat_hold.hold_seats.count).to eq(10)
      expect(booking.invoice.total_cents).to eq(16_200)

      # Paid, each ticket takes one of the held seats.
      seat_ids = booking.held_seats.map(&:id)
      expect(pay_online(booking.invoice)).to be(true)
      booking.reload
      expect(booking.status).to eq("ticketed")
      expect(booking.seat_hold.released_at).to be_present
      expect(booking.ticket_order.tickets.pluck(:seat_id)).to match_array(seat_ids)
      expect(seated.inventory.remaining(tier: balcony)).to eq(8)
      get tickets_group_path(token: booking.token)
      expect(response).to have_http_status(:ok)
    end

    it "won't hold a block the zone can't seat, and seats that were let go can be held again" do
      book(on: seated, tier: balcony, seats: 19, comps: 0)
      expect(response).to have_http_status(:unprocessable_entity)
      expect(response.body).to include("Only 18 seats of that type are left")

      first = book(on: seated, tier: balcony, seats: 18, comps: 0)
      expect(first.seat_hold.hold_seats.count).to eq(18)
      post manage_release_ticket_listing_group_path(seated, first)
      expect(first.reload.status).to eq("canceled")
      expect(seated.inventory.remaining(tier: balcony)).to eq(18)

      second = book(on: seated, tier: balcony, seats: 18, comps: 0, name: "Hartwell & Co.")
      expect(second).to have_attributes(name: "Hartwell & Co.", status: "booked")
      expect(second.seat_hold.hold_seats.count).to eq(18)
    end
  end
end
