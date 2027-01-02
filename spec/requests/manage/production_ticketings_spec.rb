# frozen_string_literal: true

require "rails_helper"

# Setting ticketing up once for a repeating production, sign-ups style: which
# dates (the box office's event types, its own, or picked by hand), when sales
# open and close, and the ticket prices for every date — then the
# production's page lists each date and how it's selling.
RSpec.describe "Production ticketing", type: :request do
  let(:password) { "Password123!" }
  let(:superadmin) { create(:user, email_address: "boisvert@gmail.com", password: password) }
  let(:org) { create(:organization, :pro, name: "Stars & Garters", owner: superadmin) }
  let(:production) { create(:production, organization: org, name: "Rising Stars") }
  let!(:first_show) { create(:show, production: production, date_and_time: 5.days.from_now.change(hour: 19, min: 30)) }
  let!(:second_show) { create(:show, production: production, date_and_time: 19.days.from_now.change(hour: 19, min: 30)) }
  let!(:rehearsal) { create(:show, :rehearsal, production: production, date_and_time: 4.days.from_now) }

  before do
    TicketingProfile.for(org).update!(enabled: true)
    create(:organization_role, :manager, user: superadmin, organization: org)
    post handle_signin_path, params: { email_address: superadmin.email_address, password: password }
    get manage_path
  end

  # Tim (2026-10-06): a listed date is for sale; "N days before" is the alternative.
  it "sells each date right away by default" do
    setup = ProductionTicketing.for(production)
    expect([ setup.schedule_mode, setup.opens_days_before ]).to eq([ "immediate", 30 ])
    get manage_edit_production_ticketing_path(production, section: "dates")
    expect(response.body.index("Right away, as soon as a date is listed")).to be < response.body.index("days before each date")
  end

  def save_tickets(rows)
    patch manage_update_production_ticketing_path(production, section: "tickets"),
          params: { production_ticketing: { ticket_tiers_attributes: rows } }
  end

  def save_dates(**attrs)
    patch manage_update_production_ticketing_path(production, section: "dates"),
          params: { production_ticketing: { enabled: "1", schedule_mode: "relative",
                                            opens_days_before: "30", online_close_minutes: "0" }.merge(attrs.except(:selected_show_ids)),
                    selected_show_ids: attrs[:selected_show_ids] }
  end

  # Tim, 2026-12-19: saved ticket types read as rows, each with one dot
  # menu; Change and Add open a window that saves one row, a move saves the
  # order, and Remove asks first. Nothing else on the other rows changes.
  it "shows saved types as rows, changes one in its window, moves one, and removes one" do
    save_tickets("0" => { name: "General", price: "20", quantity: "60", position: "0" },
                 "1" => { name: "Student", price: "15", quantity: "", position: "1" })
    tiers = production.reload.production_ticketing.ticket_tiers
    general = tiers.find_by!(name: "General")
    student = tiers.find_by!(name: "Student")

    get manage_edit_production_ticketing_path(production, section: "tickets")
    page = Nokogiri::HTML(response.body)
    expect(page.css("[data-type-row]").map { |row| row.css("[data-row-actions]").each(&:remove); row.text.squish }).to eq(
      [ "General Online and at the door $20.00 60 seats", "Student Online and at the door $15.00 No limit" ]
    )
    expect(page.at_css("[data-add-type]").text.squish).to eq("+ Add a ticket type")
    expect(page.at_css("[data-type-window='t#{student.id}']").text.squish).to include("Change Student", "Price", "Seats", "Where it sells", "Description (optional)")
    expect(page.css("input[type=text][name*='ticket_tiers_attributes']").select { |i| i.ancestors("[data-type-rows]").any? }).to be_empty

    # Change one: the other keeps its price.
    save_tickets("0" => { id: student.id, name: "Student", price: "12", quantity: "30", sells_at: "door", description: "With a student card" })
    expect([ student.reload.price_cents, student.quantity, student.sells_at, student.description ]).to eq([ 1_200, 30, "door", "With a student card" ])
    expect(general.reload.price_cents).to eq(2_000)

    # A move sends ids and positions only.
    save_tickets("0" => { id: student.id, position: "0" }, "1" => { id: general.id, position: "1" })
    expect([ general.reload, student.reload ].map { |t| [ t.position, t.price_cents ] }).to eq([ [ 1, 2_000 ], [ 0, 1_200 ] ])

    # Add one.
    save_tickets("0" => { name: "Front row", price: "40", quantity: "12", position: "2", sells_at: "online" })
    expect(tiers.reload.find_by!(name: "Front row").price_cents).to eq(4_000)

    # Remove asks first, then sends the one row.
    get manage_edit_production_ticketing_path(production, section: "tickets")
    expect(response.body).to include("Remove Student?")
    save_tickets("0" => { id: student.id, _destroy: "1" })
    expect(production.reload.production_ticketing.ticket_tiers.map(&:name)).to contain_exactly("General", "Front row")
  end

  it "goes straight to the production when there's only one, and asks which when there are several" do
    get manage_new_production_ticketing_path
    expect(response).to redirect_to(manage_production_ticketing_path(production))

    create(:production, organization: org, name: "The Late Show")
    get manage_new_production_ticketing_path
    expect(response.body).to include("Which production?")
  end

  it "sets it up: prices once, then which dates, and every matching date goes on sale" do
    get manage_production_ticketing_path(production)
    expect(response.body).to include("Not set up", "Sell tickets for every date of Rising Stars", "Set it up")

    get manage_edit_production_ticketing_path(production, section: "tickets")
    expect(response.body).to include('value="General admission"', "Drag to reorder", "Move up", "Add a ticket type", "Add a bundle")
    # A plain ticket type never asks how many it admits; only a bundle row does.
    plain = response.body.split('data-nested-form-target="template"').first
    expect(plain).not_to include("People the bundle admits")

    save_tickets("0" => { name: "General", price: "20", quantity: "60", position: "1" },
                 "1" => { name: "Student", price: "$15.00", quantity: "", position: "0" },
                 "2" => { name: "", price: "", quantity: "", position: "2" })
    setup = production.reload.production_ticketing
    expect(setup.ticket_tiers.map { |t| [ t.name, t.price_cents, t.quantity ] }).to eq([ [ "Student", 1_500, nil ], [ "General", 2_000, 60 ] ])
    expect(setup.enabled).to be(false)

    get manage_edit_production_ticketing_path(production, section: "dates")
    expect(response.body).to include("Which dates sell tickets", "Override your box office&#39;s event types for Rising Stars",
                                     "By event type", "Specific dates", "When sales open and close")
    expect(response.body).not_to include("All performances")

    save_dates
    expect(flash[:notice]).to eq("Saved. 2 dates added.")
    expect([ first_show, second_show ].map { |s| s.reload.ticket_listing&.inherits_tiers }).to eq([ true, true ])
    expect(rehearsal.reload.ticket_listing).to be_nil
    expect(first_show.ticket_listing.on_sale_at).to eq(first_show.date_and_time - 30.days)

    get manage_production_ticketing_path(production)
    expect(response.body).to include("Selling", "Shows", "New dates join on their own",
                                     manage_ticket_listing_path(first_show.ticket_listing), "/t/#{production.reload.short_link.code}")
    # One Settings link, the way a date's page has, instead of a link per tab.
    expect(response.body).to include("Dates, ticket prices, products, sales, refunds, and codes", %(href="#{manage_edit_production_ticketing_path(production)}"))
    expect(response.body).not_to include("Select dates", "Tickets and prices")
    get manage_ticket_listings_path
    expect(response.body).to include("Rising Stars", "2 dates")
  end

  it "pauses every date when switched off, and resumes them when switched on" do
    save_tickets("0" => { name: "General", price: "20", position: "0" })
    save_dates
    expect(first_show.reload.ticket_listing.status).to eq("on_sale")

    save_dates(enabled: "0")
    expect(flash[:notice]).to start_with("Off.")
    expect([ first_show.reload.ticket_listing.status, second_show.reload.ticket_listing.status ]).to eq(%w[paused paused])
    get manage_production_ticketing_path(production)
    expect(response.body).to include(">Off<", "Turn it on", "Paused")

    save_dates(enabled: "1")
    expect(first_show.reload.ticket_listing.status).to eq("on_sale")
  end

  it "takes dates picked by hand, and drops a date nobody bought when it's unpicked" do
    save_tickets("0" => { name: "General", price: "20", position: "0" })
    save_dates(own_dates: "1", event_matching: "manual", selected_show_ids: [ first_show.id, second_show.id ])
    expect(production.reload.production_ticketing.selected_shows).to contain_exactly(first_show, second_show)

    save_dates(own_dates: "1", event_matching: "manual", selected_show_ids: [ "", first_show.id.to_s ])
    expect(flash[:notice]).to eq("Saved. 1 removed.")
    expect(second_show.reload.ticket_listing).to be_nil

    get manage_production_ticketing_path(production)
    expect(response.body).to include("upcoming date picked by hand")
    expect(response.body).not_to include("New dates join on their own")
  end

  # Tim, 2026-12-12: which kinds of event sell is the box office's, unless
  # the production overrides it with its own.
  it "uses the box office's event types until the production overrides them" do
    save_tickets("0" => { name: "General", price: "20", position: "0" })
    save_dates
    expect(production.reload.production_ticketing.event_matching).to be_nil
    expect(rehearsal.reload.ticket_listing).to be_nil

    save_dates(own_dates: "1", event_matching: "event_types", event_type_filter: [ "" ])
    expect(flash[:alert]).to eq("Choose at least one kind of event, or choose Specific dates.")

    save_dates(own_dates: "1", event_matching: "event_types", event_type_filter: [ "", "show", "rehearsal" ])
    setup = production.reload.production_ticketing
    expect([ setup.event_matching, setup.event_type_filter ]).to eq([ "event_types", %w[show rehearsal] ])
    expect(rehearsal.reload.ticket_listing).to be_present
    get manage_production_ticketing_path(production)
    expect(response.body).to include("Shows and rehearsals")

    save_dates(own_dates: "0", event_matching: "event_types", event_type_filter: [ "", "rehearsal" ])
    expect([ setup.reload.event_matching, setup.event_type_filter ]).to eq([ nil, [] ])
    expect(rehearsal.reload.ticket_listing).to be_nil
  end

  # Tim, 2026-11-11: a canceled date with nothing sold was reported as "1 date
  # no longer matches your settings. It has tickets sold, so it stays on sale."
  it "names an unpicked date that sold and stays on sale, and says nothing about a canceled one" do
    save_tickets("0" => { name: "General", price: "20", position: "0" })
    save_dates
    second_show.update!(canceled: true)
    second_show.ticket_listing.update_columns(status: "canceled")

    get manage_production_ticketing_path(production)
    expect(response.body).not_to include("Still on sale", "No longer in your selection")

    create(:ticket_order, ticket_listing: first_show.ticket_listing, status: "paid", paid_at: Time.current)
    save_dates(own_dates: "1", event_matching: "manual", selected_show_ids: [ "" ])
    get manage_production_ticketing_path(production)
    expect(response.body).to include("Still on sale", first_show.date_and_time.strftime("%A, %B %-d at %-l:%M %p"),
                                     "no longer one of the dates you chose to sell", "Open that date")
    expect(response.body.scan("No longer in your selection").size).to eq(1)
  end

  # Cash at the door cascades like the fees (Tim, 2026-11-13): the box
  # office's, unless the production says, unless the date says.
  it "lets a production, then a date, say how cash is taxed" do
    # The production's Fees and taxes tab: the one override switch, its line
    # a link to the box office's own settings.
    get manage_edit_production_ticketing_path(production, section: "fees")
    expect(response.body).to include("Cash at the door", "your box office&#39;s fees, prices, and cash settings</a>", "for Rising Stars", "How prices are shown",
                                     manage_ticketing_settings_section_path(section: "tax"), "Tax on tickets")
    # The order limit is its own override, on Basic info.
    get manage_edit_production_ticketing_path(production, section: "dates")
    expect(response.body).to include("your box office&#39;s order limit</a>", "Low seats note")

    patch manage_update_production_ticketing_path(production, section: "sales"), params: { from: "fees", production_ticketing: { own_fees: "1", cash_tax: "included" } }
    expect(response).to redirect_to(manage_edit_production_ticketing_path(production, section: "fees"))
    expect(production.reload.production_ticketing.cash_tax).to eq("included")
    listing = production.production_ticketing.listings.first
    if listing
      expect(listing.effective_cash_tax).to eq("included")
      patch manage_ticket_listing_path(listing), params: { section: "sales", ticket_listing: { own_fees: "1", cash_tax: "same", fee_mode: "org", own_orders: "1", max_per_order: "4" } }
      expect(listing.reload.effective_cash_tax).to eq("same")
      expect([ listing.fee_mode, listing.max_per_order ]).to eq([ "org", 4 ])
      # Each box's switch off, and what it covers follows the production again.
      patch manage_ticket_listing_path(listing), params: { section: "sales", ticket_listing: { own_fees: "0", own_orders: "1", max_per_order: "4" } }
      expect(listing.reload.attributes.slice("fee_mode", "cash_tax", "max_per_order")).to eq("fee_mode" => nil, "cash_tax" => nil, "max_per_order" => 4)
      patch manage_ticket_listing_path(listing), params: { section: "sales", ticket_listing: { own_fees: "0", own_orders: "0" } }
      expect(listing.reload.attributes.slice("fee_mode", "cash_tax", "max_per_order", "low_stock_threshold").values).to all(be_nil)
      expect(listing.effective_cash_tax).to eq("included")
    end

    # How prices show follows the same switch, down to the date.
    patch manage_update_production_ticketing_path(production, section: "sales"), params: { from: "fees", production_ticketing: { own_fees: "1", price_display: "base" } }
    expect(production.reload.production_ticketing.price_display).to eq("base")
    expect(production.production_ticketing.listings.first&.prices_before_extras?).to be(true) if production.production_ticketing.listings.any?

    patch manage_update_production_ticketing_path(production, section: "sales"), params: { production_ticketing: { own_fees: "0" } }
    expect(production.reload.production_ticketing.attributes.slice("fee_mode", "cash_tax", "price_display").values).to all(be_nil)

    patch manage_update_production_ticketing_path(production, section: "sales"), params: { from: "dates", production_ticketing: { own_orders: "1", max_per_order: "6" } }
    expect(response).to redirect_to(manage_edit_production_ticketing_path(production, section: "dates"))
    expect(production.reload.production_ticketing.max_per_order).to eq(6)
    patch manage_update_production_ticketing_path(production, section: "sales"), params: { from: "dates", production_ticketing: { own_orders: "0" } }
    expect(production.reload.production_ticketing.max_per_order).to be_nil
  end

  it "saves seats, fees and words for every date, and production-wide codes" do
    patch manage_update_production_ticketing_path(production, section: "sales"),
          params: { production_ticketing: { max_per_order: "6", fee_mode: "org", title: "Rising Stars Showcase", door_note: "" } }
    setup = production.reload.production_ticketing
    expect(setup.attributes.slice("max_per_order", "fee_mode", "title", "door_note"))
      .to eq("max_per_order" => 6, "fee_mode" => "org", "title" => "Rising Stars Showcase", "door_note" => nil)

    post manage_production_ticketing_codes_path(production), params: { ticket_discount_code: { code: "friends", kind: "fixed", amount: "5" } }
    code = org.ticket_discount_codes.sole
    expect([ code.code, code.production_id, code.amount_cents ]).to eq([ "FRIENDS", production.id, 500 ])
    get manage_edit_production_ticketing_path(production, section: "codes")
    expect(response.body).to include("FRIENDS", "$5.00 off")

    delete manage_production_ticketing_code_path(production, code_id: code.id)
    expect(code.reload.active).to be(false)
  end

  # A show renamed after its links went out (Tim, 2026-11-09): the ticket
  # page's address is the production's own unless Sales & page gives it one.
  it "gives the ticket page its own address, or the production's when blank" do
    get manage_edit_production_ticketing_path(production, section: "sales")
    expect(response.body).to include("Address", %(placeholder="#{production.public_key}"), "Links to the old address keep working.")

    save = ->(key) { patch manage_update_production_ticketing_path(production, section: "sales"), params: { production_ticketing: { page_key: key } } }
    save.("The-Holly-Problem")
    expect(production.reload.ticket_page_key).to eq("the-holly-problem")

    save.("no")
    expect(flash[:alert]).to eq("The address must be 3 to 30 lowercase letters, numbers, and hyphens")
    other = create(:production, organization: org, name: "Other Show")
    save.(other.public_key)
    expect(flash[:alert]).to eq("That address is already taken by another page.")
    expect(production.reload.ticket_page_key).to eq("the-holly-problem")

    # Its own public URL typed in, or blank, is the production's again; the
    # one it had is remembered.
    save.(production.public_key)
    setup = production.reload.production_ticketing
    expect([ setup.page_key, setup.old_page_keys, production.ticket_page_key ]).to eq([ nil, [ "the-holly-problem" ], production.public_key ])
  end

  # The Codes tab's ⋯ menu (Tim, 2026-11-07): export the codes as a
  # spreadsheet, import a spreadsheet's.
  it "exports its codes and imports a spreadsheet's, skipping the ones already there" do
    org.ticket_discount_codes.create!(production: production, code: "FRIENDS", kind: "fixed", amount_cents: 500)
    get manage_production_ticketing_codes_export_path(production)
    expect(response.headers["Content-Disposition"]).to include("rising-stars-discount-codes.csv")
    expect(response.body.lines.map(&:chomp)).to eq([ "Code,Kind,Amount,Most uses,Minimum tickets,Shared with", "FRIENDS,$ off,5.00,,,Production team and cast" ])

    file = Rack::Test::UploadedFile.new(StringIO.new("Code,Kind,Amount\nFRIENDS,$ off,5\nCAST,% off,20\n"), "text/csv", original_filename: "codes.csv")
    post manage_production_ticketing_codes_import_path(production), params: { file: file }
    expect(flash[:notice]).to eq("Added CAST. Already here, skipped: FRIENDS.")
    expect(org.ticket_discount_codes.where(production: production, active: true).pluck(:code)).to contain_exactly("FRIENDS", "CAST")

    get manage_edit_production_ticketing_path(production, section: "codes")
    expect(response.body).to include("Export codes", "Import codes", "export-codes-modal", "import-codes-modal")
  end

  it "can't reach another theater's production" do
    other = create(:production, organization: create(:organization, :pro))
    get manage_production_ticketing_path(other)
    expect(response).to have_http_status(:not_found)
    patch manage_update_production_ticketing_path(other, section: "dates"), params: { production_ticketing: { enabled: "1" } }
    expect(response).to have_http_status(:not_found)
    expect(ProductionTicketing.where(production: other)).to be_empty
  end

  # Tim (2026-10-02): a date's Settings work like the production's, with a
  # bar saying it's this date only; the date sits under its production.
  describe "one date's settings" do
    before do
      save_tickets("0" => { name: "General", price: "20", quantity: "60", position: "0" })
      save_dates
    end

    let(:listing) { first_show.reload.ticket_listing }

    it "says it's this date only, shows the production's prices, and can give the date its own" do
      get manage_ticket_listing_path(listing)
      expect(response.body).to include(manage_production_ticketing_path(production), ">Rising Stars<")

      # A date's tabs run as its production's do, and open on Basic info.
      get manage_edit_ticket_listing_path(listing)
      tabs = Nokogiri::HTML(response.body).css("nav[aria-label='Settings sections'] a").map { |a| a.text.squish }
      # Under their headings: What you sell (1.4's Seating last), Money, Buyers' pages.
      expect(tabs).to eq([ "Basic info", "Tickets", "Discount codes", "Products", "Seating", "Fees and taxes", "Comps", "Refunds", "Donations", "Ticket page", "Transferring tickets" ])
      # ...all but Checkout boxes (the mailing lists a checkout offers are the production's, never one date's)
      # and Pricing rules (a production's, for all its dates).
      expect(tabs).to match_array(Manage::ProductionTicketingsController::SECTIONS.values - [ "Checkout boxes", "Pricing rules" ])
      expect(response.body).to include("When sales open and close")

      get manage_edit_ticket_listing_path(listing, section: "tickets")
      expect(response.body).to include("Settings for #{listing.show.date_and_time.strftime('%a, %b %-d')}", "only.",
                                       "uses Rising Stars&#39; ticketing", "Rising Stars&#39; ticket types and prices</a>", "for this date",
                                       "<fieldset disabled", "General", "Discount codes")

      # The switch on, with a price of this date's own.
      copy = listing.ticket_tiers.sole
      patch manage_ticket_listing_path(listing), params: { section: "tickets", ticket_listing: {
        own_prices: "1", ticket_tiers_attributes: { "0" => { id: copy.id, name: "General", price: "18", quantity: "60", position: "0" } }
      } }
      expect(listing.reload.inherits_tiers).to be(false)
      expect(listing.ticket_tiers.active.sole.attributes.slice("price_cents", "source_tier_id")).to eq("price_cents" => 1_800, "source_tier_id" => nil)
      get manage_edit_ticket_listing_path(listing, section: "tickets")
      expect(response.body).to include("Add a ticket type")
      expect(response.body).not_to include("<fieldset disabled")

      setup = ProductionTicketing.find_by!(production: production)
      setup.ticket_tiers.sole.update!(price_cents: 2_500)
      ProductionTicketingSync.sync_all!(setup)
      expect(listing.ticket_tiers.active.sole.price_cents).to eq(1_800)

      # The switch off again: back to the production's, the unsold own type gone.
      patch manage_ticket_listing_path(listing), params: { section: "tickets", ticket_listing: { own_prices: "0" } }
      expect(listing.reload.inherits_tiers).to be(true)
      expect(listing.ticket_tiers.map(&:price_cents)).to eq([ 2_500 ])
    end

    # One way to override (Tim, 2026-11-13): a box's switch. On, the date has
    # its own; off, what the box covers is cleared and it follows again.
    it "gives a date its own page words by the box's switch, and clears them when it's switched off" do
      get manage_edit_ticket_listing_path(listing, section: "page")
      doc = Nokogiri::HTML(response.body)
      expect(doc.css("[data-own-switch]").map { |n| n["data-own-switch"] }).to eq(%w[ticket_listing_own_page ticket_listing_own_ages ticket_listing_own_colors])
      # One line each: the switch, then the words, the settings a link to the production's.
      expect(doc.css("[data-own-switch] [data-override-line]").map { |n| n.text.squish }).to eq([
        "Override Rising Stars' ticket page words for this date", "Override Rising Stars' ages settings for this date",
        "Override your box office's page colors for this date"
      ])
      expect(doc.css("[data-override-line] a").map { |a| a["href"] }.uniq).to eq([
        manage_edit_production_ticketing_path(production, section: "sales"), manage_ticketing_settings_section_path(section: "page")
      ])

      patch manage_ticket_listing_path(listing), params: { section: "page", ticket_listing: { own_page: "1", title: "Closing night", door_note: "Doors at 7" } }
      expect(listing.reload.attributes.slice("title", "door_note")).to eq("title" => "Closing night", "door_note" => "Doors at 7")

      patch manage_ticket_listing_path(listing), params: { section: "page", ticket_listing: { own_page: "0" } }
      expect(listing.reload.attributes.slice("title", "door_note", "accessibility_note").values).to all(be_nil)
    end

    # The date's own Fees and taxes tab: all three choices follow one
    # override, and each falls back a level at a time.
    it "overrides fees, how prices show and cash on the date's Fees and taxes tab, and clears all three when switched off" do
      profile = TicketingProfile.for(org)
      expect([ listing.effective_fee_mode, listing.effective_price_display, listing.effective_cash_tax ])
        .to eq([ profile.default_fee_mode, profile.price_display, profile.cash_tax ])

      patch manage_ticket_listing_path(listing), params: { section: "fees", ticket_listing: { own_fees: "1", fee_mode: "org", price_display: "base", cash_tax: "included" } }
      expect(response).to redirect_to(manage_edit_ticket_listing_path(listing, section: "fees"))
      fresh = TicketListing.find(listing.id)
      expect([ fresh.effective_fee_mode, fresh.effective_price_display, fresh.effective_cash_tax ]).to eq(%w[org base included])
      expect(fresh.prices_before_extras?).to be(true)
      expect(fresh.cash_tax_mode).to eq("included")

      # The production's own sit between the date and the box office.
      patch manage_ticket_listing_path(listing), params: { section: "fees", ticket_listing: { own_fees: "0" } }
      production.reload.production_ticketing.update!(price_display: "base")
      fresh = TicketListing.find(listing.id)
      expect(fresh.attributes.slice("fee_mode", "price_display", "cash_tax").values).to all(be_nil)
      expect(fresh.effective_price_display).to eq("base")
      expect(fresh.effective_fee_mode).to eq(profile.default_fee_mode)
    end

    it "keeps each tab's form to itself" do
      get manage_edit_ticket_listing_path(listing, section: "sales")
      expect(response.body).to include("When sales open and close", "Most tickets in one order")
      expect(response.body).not_to include("Who pays our 50 cents")
      get manage_edit_ticket_listing_path(listing, section: "fees")
      expect(response.body).to include("Fees, prices, and cash", "Who pays our 50 cents", "How prices are shown", "Cash at the door", "Tax on tickets")
      get manage_edit_ticket_listing_path(listing, section: "codes")
      expect(response.body).to include("This date's own codes", "Rising Stars&#39; discount codes</a>")
    end
  end
end
