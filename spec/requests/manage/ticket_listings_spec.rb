# frozen_string_literal: true

require "rails_helper"

# Running each date: prices and seats, the sales window, the fee switch,
# codes. (Setting a production's dates up at once: production_ticketings_spec.)
RSpec.describe "Manage ticket listings", type: :request do
  let(:password) { "Password123!" }
  let(:superadmin) { create(:user, email_address: "boisvert@gmail.com", password: password) }
  let(:org) { create(:organization, :pro, name: "Stars & Garters", owner: superadmin) }
  let(:production) { create(:production, organization: org, name: "Improvised Animorphs") }
  let!(:friday) { create(:show, production: production, date_and_time: 3.days.from_now.change(hour: 19, min: 30)) }
  let!(:saturday) { create(:show, production: production, date_and_time: 4.days.from_now.change(hour: 19, min: 30)) }
  let!(:rehearsal) { create(:show, :rehearsal, production: production, date_and_time: 2.days.from_now) }

  before do
    create(:organization_role, :manager, user: superadmin, organization: org)
    post handle_signin_path, params: { email_address: superadmin.email_address, password: password }
    get manage_path
  end

  it "lists every production in a slim line: its next date, the next few in a drawer, then those with none coming" do
    dates = (1..8).map do |n|
      TicketListing.create!(show: create(:show, production: production, date_and_time: (n * 3).days.from_now.change(hour: 20)), status: "on_sale")
    end
    quiet = create(:production, organization: org, name: "Last Season")
    ProductionTicketing.for(quiet)
    # The production's wide image (never a poster) leads its line, and a
    # production without one gets its two letters in the same box (Tim,
    # 2026-11-08).
    production.wide_image.attach(fixture_file_upload("test_image.png", "image/png"))

    get manage_ticket_listings_path
    body = response.body
    expect(body.scan("aspect-video rounded overflow-hidden").size).to eq(1)
    expect(Nokogiri::HTML(body).css("[data-wide-thumb-letters]").map { |box| box.text.squish }).to eq([ "LS" ])
    # The drawer under a production hangs stepped in, as on Ticketing home.
    expect(body).to include(%(<details class="group mx-3">))
    expect(body).to include("8 dates", "7 more dates", "All 8 dates of Improvised Animorphs",
                            manage_ticket_listing_path(dates.first), manage_ticket_listing_path(dates[5]), "No dates coming up", "Last Season")
    expect(body).not_to include(manage_ticket_listing_path(dates[6]), "this week")
    expect(body.index("Improvised Animorphs")).to be < body.index("Last Season")
  end

  describe "running a date" do
    let!(:listing) { TicketListing.create!(show: friday) }
    let!(:general) { listing.ticket_tiers.create!(name: "General", price_cents: 2_000, quantity: 60) }

    # Andy opened this page after curtain, tapped its sales link and found
    # sales closed (Tim, 2026-10-16). While the door is open it leads with it.
    it "leads with the Door while it's open, folding online sales away before curtain and dropping them after" do
      listing.update!(status: "on_sale")
      door = door_path(listing)

      travel_to(friday.date_and_time - 4.days) do
        get manage_ticket_listing_path(listing)
        expect(response.body).not_to include("data-door-card")
        expect(response.body.gsub(/\s+/, " ")).to include("<span>Visit</span>", "Pause sales")
      end

      travel_to(friday.date_and_time.change(hour: 17)) do
        get manage_ticket_listing_path(listing)
        expect(response.body).to include(%(data-door-card="presale"), "Check-in is open", "The show starts at 7:30 PM",
                                         "Online sales close at 7:30 PM", %(href="#{door}"))
        expect(response.body).to include("Visit", "Pause sales") # folded under the Door, still there
      end

      travel_to(friday.date_and_time + 40.minutes) do
        get manage_ticket_listing_path(listing)
        expect(response.body).to include(%(data-door-card="door"), "Selling at the door", "The show started at 7:30 PM",
                                         "Online sales closed when it started.", %(href="#{door}"))
        expect(response.body.gsub(/\s+/, " ")).not_to include("Pause sales", "Close online sales", "<span>Visit</span>")
      end

      travel_to(friday.date_and_time.tomorrow.change(hour: 3)) do
        get manage_ticket_listing_path(listing)
        expect(response.body).not_to include("data-door-card")
      end
    end

    it "says a title of its own on its page, and only one of its own" do
      get manage_ticket_listing_path(listing)
      expect(response.body).not_to include("This date's own title")

      listing.update!(title: "Twilight: Breaking Dawn Part 2")
      get manage_ticket_listing_path(listing)
      expect(response.body).to include("This date's own title", "Twilight: Breaking Dawn Part 2",
                                       manage_edit_ticket_listing_path(listing, section: "page"))

      # The suggested show name, or the production's own, isn't a title of its own.
      listing.update!(title: nil)
      friday.update!(secondary_name: friday.suggested_name)
      expect(TicketListing.find(listing.id).own_title).to be_nil
      friday.update!(secondary_name: "Opening Night")
      expect(TicketListing.find(listing.id).own_title).to eq("Opening Night")
      listing.update!(title: "Improvised Animorphs")
      expect(TicketListing.find(listing.id).own_title).to be_nil
    end

    it "lists its production on Shows, and the date on the production's page, draft then on sale" do
      get manage_ticket_listings_path
      expect(response.body).to include("Improvised Animorphs", manage_production_ticketing_path(production), "1 date")

      get manage_production_ticketing_path(production)
      expect(response.body).to include(manage_ticket_listing_path(listing), "Draft", "Not set up")

      post manage_ticket_listing_status_path(listing), params: { status: "on_sale" }
      expect(listing.reload.status).to eq("on_sale")
      get manage_production_ticketing_path(production)
      expect(response.body).to include("On sale").and include("of 60")
    end

    # Tim, 2026-12-08: a date's type was replaced, the 4 on Ticket Tailor
    # saved on the old one were out of sight in the window, and 7 typed on
    # the new one made 11.
    it "keeps a retired type's tickets sold elsewhere in the window, so they can be seen and changed" do
      listing.update!(status: "on_sale")
      tailor = org.ticket_sources.create!(name: "Ticket Tailor")
      old = listing.ticket_tiers.create!(name: "General for 1", price_cents: 1_500, quantity: 60)
      TicketOutsideSales.record!(listing, { tailor.id => { old.id.to_s => { "tickets" => "4", "amount" => "60" } } })

      # Retired with nothing bought here: it is kept, with its 4, not deleted with them.
      old.retire!
      expect(old.reload.archived_at).to be_present
      expect(listing.inventory.outside_sold).to eq(4)

      get manage_ticket_listing_path(listing)
      window = Nokogiri::HTML(response.body).at_css("#outside-sales-modal")
      line = window.at_css("[data-retired-type]")
      expect(line.text.squish).to include("Ticket Tailor", "General for 1 no longer sold")
      expect(line.at_css("input[name='sales[#{tailor.id}][#{old.id}][tickets]']")["value"]).to eq("4")
      # A new site gets no line for a type that is no longer sold.
      expect(window.at_css("input[name='sales[new][#{old.id}][tickets]']")).to be_nil
      # The table by ticket type lists it, since its 4 count.
      expect(response.body).to include("General for 1 (no longer sold)")

      # A form that doesn't name the retired type leaves its numbers alone.
      patch manage_ticket_listing_outside_sales_path(listing), params: { sales: { tailor.id.to_s => { general.id.to_s => { tickets: "7", amount: "105" } } } }
      expect(listing.reload.inventory.outside_sold).to eq(11)

      # Cleared in the window, the 4 go, and the site's line in the show's financials follows.
      patch manage_ticket_listing_outside_sales_path(listing),
            params: { sales: { tailor.id.to_s => { general.id.to_s => { tickets: "7", amount: "105" }, old.id.to_s => { tickets: "", amount: "" } } } }
      expect(flash[:notice]).to eq("7 tickets sold elsewhere, off this show's seats.")
      expect(listing.ticket_outside_sales.where(ticket_tier: old)).to be_empty
      expect(friday.show_financials.ticket_sales_lines.find_by(ticket_source: tailor).attributes.values_at("tickets_sold", "amount")).to eq([ 7, 105.to_d ])
      get manage_ticket_listing_path(listing)
      expect(Nokogiri::HTML(response.body).at_css("#outside-sales-modal [data-retired-type]")).to be_nil
    end

    it "records tickets sold on other sites by ticket type, takes those seats here, and says why" do
      listing.update!(status: "on_sale")
      vip = listing.ticket_tiers.create!(name: "VIP", price_cents: 3_500, quantity: 10)
      eventbrite = org.ticket_sources.create!(name: "Eventbrite")

      get manage_ticket_listing_path(listing)
      expect(response.body).to include("Sold elsewhere", 'id="outside-sales-modal"', 'id="comps-modal"', "Eventbrite")
      expect(response.body).not_to include("Issue comps</div>")

      patch manage_ticket_listing_outside_sales_path(listing), params: {
        new_source_name: "Ticket Tailor",
        sales: { eventbrite.id.to_s => { general.id.to_s => { tickets: "4", amount: "$80" } },
                 "new" => { vip.id.to_s => { tickets: "6", amount: "" } } }
      }
      expect(response).to redirect_to(manage_ticket_listing_path(listing))
      expect(flash[:notice]).to eq("10 tickets sold elsewhere, off this show's seats.")

      tailor = org.ticket_sources.find_by!(name: "Ticket Tailor")
      lines = friday.show_financials.ticket_sales_lines.index_by(&:ticket_source_id)
      expect(lines[eventbrite.id].attributes.values_at("tickets_sold", "amount")).to eq([ 4, 80.to_d ])
      expect(lines[tailor.id].attributes.values_at("tickets_sold", "amount")).to eq([ 6, 0.to_d ])
      expect([ listing.inventory.remaining(tier: general), listing.inventory.remaining(tier: vip) ]).to eq([ 56, 4 ])

      get manage_ticket_listing_path(listing)
      # Sold counts every ticket sold, here or elsewhere, and says where.
      # Here and elsewhere, each with its money; the whole picture under Sold here.
      expect(response.body).to include("6 on Ticket Tailor", "4 on Eventbrite", "Sold here", "10 of 70 sold in all", "Ticket type", "Add another site")
      expect(response.body).to include("Ticket sales elsewhere", "$80.00", "$80 on Eventbrite", "$0 here")
      expect(response.body).not_to include("$0 on Ticket Tailor")
      # The same table as the show's day in Settle up: a line for every site and ticket type, and a new site's lines last.
      expect(response.body.scan(/name="sales\[#{eventbrite.id}\]\[\d+\]\[tickets\]"/).size).to eq(2)
      expect(response.body.scan(/name="sales\[new\]\[\d+\]\[tickets\]"/).size).to eq(2)
      expect(response.body).not_to include("Add a ticket type", "data-tier-chip")

      # The show's record shows those rows but doesn't let anyone type over
      # them; they're changed on the ticketing page or the show's day.
      get manage_money_show_financials_path(friday)
      expect(response.body).to include("Outside tickets", "4 General</span>", "", "6 VIP</span>", "")
      expect(response.body).not_to match(/ticket_sales_lines_attributes\]\[\d+\]\[ticket_source_id\]"[^>]*value="#{eventbrite.id}"/)
    end

    it "pauses, resumes and closes, but never jumps a step that doesn't exist" do
      post manage_ticket_listing_status_path(listing), params: { status: "paused" }
      expect(flash[:alert]).to be_present
      expect(listing.reload.status).to eq("draft")

      listing.update!(status: "on_sale")
      post manage_ticket_listing_status_path(listing), params: { status: "paused" }
      post manage_ticket_listing_status_path(listing), params: { status: "closed" }
      expect(listing.reload.status).to eq("closed")
    end

    it "edits prices in place: changes, additions, and removing an unsold one" do
      vip = listing.ticket_tiers.create!(name: "VIP", price_cents: 3_500)
      patch manage_ticket_listing_path(listing), params: { section: "tickets", ticket_listing: {
        fee_mode: "org",
        ticket_tiers_attributes: {
          "0" => { id: general.id, name: "General", price: "22.50", quantity: "50" },
          "1" => { id: vip.id, name: "VIP", price: "35", quantity: "", _destroy: "1" },
          "2" => { name: "Student", price: "12", quantity: "10" },
          "3" => { name: "", price: "", quantity: "" }
        }
      } }

      expect(response).to redirect_to(manage_edit_ticket_listing_path(listing, section: "tickets"))
      expect(listing.reload.effective_fee_mode).to eq("org")
      expect(listing.ticket_tiers.active.map { |t| [ t.name, t.price_cents, t.quantity ] })
        .to eq([ [ "General", 2_250, 50 ], [ "Student", 1_200, 10 ] ])
      expect(TicketTier.exists?(vip.id)).to be(false)
    end

    it "keeps a sold price for its buyers when it's removed, and won't cut seats below what's sold" do
      order = create(:ticket_order, ticket_listing: listing, status: "paid")
      2.times { create(:ticket, ticket_order: order, ticket_tier: general) }

      patch manage_ticket_listing_path(listing), params: { ticket_listing: { ticket_tiers_attributes: {
        "0" => { id: general.id, name: "General", price: "20", quantity: "1" }
      } } }
      expect(response).to have_http_status(:unprocessable_content)
      expect(response.body).to include("fewer than the 2 already sold")

      patch manage_ticket_listing_path(listing), params: { ticket_listing: { ticket_tiers_attributes: {
        "0" => { id: general.id, name: "General", price: "20", quantity: "60", _destroy: "1" }
      } } }
      expect(general.reload.archived_at).to be_present
    end

    it "takes discount codes, and switches off a used one rather than deleting it" do
      post manage_ticket_listing_codes_path(listing), params: { ticket_discount_code: { code: "friends", kind: "fixed", amount: "5" } }
      code = listing.ticket_discount_codes.sole
      expect([ code.code, code.amount_cents ]).to eq([ "FRIENDS", 500 ])

      create(:ticket_order, ticket_listing: listing, ticket_discount_code: code, status: "paid")
      delete manage_ticket_listing_code_path(listing, code_id: code.id)
      expect(code.reload.active).to be(false)
    end

    it "imports a spreadsheet's codes as this date's own, and exports them" do
      post manage_ticket_listing_codes_import_path(listing), params: { text: "Code,Amount\nFRIENDS,5\n" }
      expect(flash[:notice]).to eq("Added FRIENDS.")
      expect(listing.reload.own_codes?).to be(true)
      expect(listing.ticket_discount_codes.sole.amount_cents).to eq(500)

      get manage_ticket_listing_codes_export_path(listing)
      expect(response.body).to include("FRIENDS,$ off,5.00")
    end

    it "removes a draft nobody has bought, but not one with orders" do
      delete manage_ticket_listing_path(listing)
      expect(TicketListing.exists?(listing.id)).to be(false)
      expect(friday.reload).to be_present

      other = TicketListing.create!(show: saturday, status: "on_sale")
      create(:ticket_order, ticket_listing: other)
      delete manage_ticket_listing_path(other)
      expect(TicketListing.exists?(other.id)).to be(true)
    end

    it "never reaches another organization's listing" do
      theirs = create(:ticket_listing)
      get manage_edit_ticket_listing_path(theirs)
      expect(response).to have_http_status(:not_found)
    end
  end
end
