# frozen_string_literal: true

require "rails_helper"

# Accessibility (accessibility plan §1, §2, §4; V1.4): a location's and
# room's answers summed up in plain words; a date's access services and
# content notes; the show page's quiet Accessibility line and the room's
# access guide; a buyer's access needs seen by the box office and the door
# only, and purged a month after the show.
RSpec.describe "Accessibility", type: :request do
  include ActiveJob::TestHelper

  let(:password) { "Password123!" }
  let(:owner) { create(:user, password: password) }
  let(:org) { create(:organization, :pro, name: "Stars & Garters", owner: owner) }
  let!(:role) { create(:organization_role, :manager, user: owner, organization: org) }
  let!(:profile) { TicketingProfile.for(org).tap { |p| p.update!(enabled: true, slug: "starsandgarters") } }
  let!(:location) { create(:location, organization: org, name: "The Lodge") }
  let(:room) { location.default_room }
  let(:production) { create(:production, organization: org, name: "Boylesque") }
  let!(:setup) { ProductionTicketing.create!(production: production, organization: org, enabled: true) }
  let!(:general) { setup.ticket_tiers.create!(name: "General", price_cents: 2_500, quantity: 50) }
  let!(:show) { create(:show, production: production, location: location, location_space: room, date_and_time: 20.days.from_now.change(hour: 19)) }
  let!(:other_show) { create(:show, production: production, location: location, location_space: room, date_and_time: 21.days.from_now.change(hour: 19)) }
  let(:listing) { ProductionTicketingDates.sync!(setup); TicketListing.find_by!(show: show) }

  before do
    post handle_signin_path, params: { email_address: owner.email_address, password: password }
    get manage_path
  end

  it "answers feature by feature on the location, lets a room differ, labels a date, and shows it all to buyers in one quiet line" do
    get manage_location_path(location)
    expect(response.body).to include("Accessibility", "Accessibility details not listed yet", manage_location_access_path(location))

    get manage_location_access_path(location)
    expect(response.body).to include("Step-free route from the street", "Who to ask", "Backstage")
    patch manage_location_access_path(location), params: {
      answers: { step_free_entry: "yes", accessible_restroom: "yes", assistive_listening: "ask", step_free_stage: "yes", lift: "no" },
      notes: { assistive_listening: "Headsets at the bar" }, location: { access_email: "access@lodge.example" }
    }
    expect(response).to redirect_to(manage_location_path(location))
    expect(location.access_answers.count).to eq(5)
    expect(location.access_profile.guest_summary).to eq("Step-free entrance, accessible restroom")
    expect(location.access_profile.backstage_summary).to eq("Step-free entrance, step-free to the stage")

    # One answer saved as it is tapped: the line, its box's count, and the guide beside it are redrawn.
    get manage_location_access_path(location)
    page = Nokogiri::HTML(response.body)
    expect(page.at_css("#access-count-getting_in").text).to eq("2 of 4 answered")
    expect(page.at_css("#access-guide-guests").text.squish).to include("Getting to The Lodge", "Step-free route from the street", "Assistive listening (loop or headsets) · Headsets at the bar", "access@lodge.example")
    expect(page.at_css("#access-guide-guests").text).not_to include("Lift to every public floor")
    expect(page.at_css("#access-guide-backstage").text.squish).to include("Step-free route to the stage")
    patch manage_location_access_path(location), params: { feature: "wide_doors", answer: "yes", note: "On Lake Street" }, as: :turbo_stream
    expect(response.media_type).to eq("text/vnd.turbo-stream.html")
    expect(response.body).to include("access-row-wide_doors", "3 of 4 answered", "Automatic or wide doors", "On Lake Street", "access-guide-guests")
    expect(location.access_answers.find_by(feature_key: "wide_doors")).to have_attributes(answer: "yes", note: "On Lake Street")
    patch manage_location_access_path(location), params: { feature: "wide_doors", mode: "clear" }, as: :turbo_stream
    expect(location.access_answers.where(feature_key: "wide_doors")).to be_empty
    expect(response.body).to include("2 of 4 answered")
    patch manage_location_access_path(location), params: { facts: "1", location: { access_phone: "312-555-0142" } }
    expect(response).to redirect_to(manage_location_access_path(location))
    expect(location.reload.access_phone).to eq("312-555-0142")

    # A room's line switched to "Different here" opens its choices and saves nothing until one is chosen;
    # switched back, the room uses its location's answer again.
    patch manage_location_space_access_path(location, room), params: { feature: "lift", mode: "open" }, as: :turbo_stream
    expect(response.body).to include("answer-lift-yes")
    expect(room.access_answers).to be_empty
    patch manage_location_space_access_path(location, room), params: { feature: "lift", answer: "yes" }, as: :turbo_stream
    expect(room.access_profile.answer("lift")).to eq("yes")
    patch manage_location_space_access_path(location, room), params: { feature: "lift", mode: "clear" }, as: :turbo_stream
    expect(response.body).to include("Same as The Lodge: No")
    expect(room.reload.access_profile.answer("lift")).to eq("no")

    # The room inherits, then says what's different here.
    get manage_location_space_access_path(location, room)
    expect(response.body).to include("Only in this room", "Same as The Lodge: Yes", "Same as The Lodge: Ask us · Headsets at the bar", "Same as The Lodge, which has not answered", "Different here")
    patch manage_location_space_access_path(location, room), params: {
      answers: { accessible_restroom: "no" }, location_space: { wheelchair_spaces: 2, wheelchair_spaces_note: "Front left, level with the stage", stage_access: "ramp" }
    }
    room.reload
    expect(room.access_answers.pluck(:feature_key)).to eq([ "accessible_restroom" ])
    room_profile = room.access_profile
    expect(room_profile.yes?("step_free_entry")).to be(true)
    expect(room_profile.inherited?("step_free_entry")).to be(true)
    expect(room_profile.answer("accessible_restroom")).to eq("no")
    expect(room_profile.guest_summary).to eq("Step-free entrance, 2 wheelchair spaces")
    get manage_location_space_path(location, room)
    expect(response.body).to include("Step-free entrance, 2 wheelchair spaces", "Front left, level with the stage")

    # A date's services and notes; the production's notes reach every date.
    patch manage_update_show_path(production, show), params: { show: {
      access_services_attributes: { "0" => { service: "interpreted", detail: "ASL", _destroy: "0" }, "1" => { service: "captioned", _destroy: "1" } },
      content_note_keys: [ "", "strobe" ], content_note_text: "A little stage smoke"
    } }
    show.reload
    expect(show.access_labels).to eq([ "Interpreted" ])
    expect(show.content_note_keys).to eq([ "strobe" ])
    patch manage_production_path(production), params: { production: { content_note_keys: [ "", "haze", "bogus" ] } }
    expect(production.reload.content_note_keys).to eq([ "haze" ])
    expect(show.effective_content_note_words).to eq([ "Haze or fog", "Strobe or flashing lights", "A little stage smoke" ])
    get manage_edit_show_path(production, show)
    expect(response.body).to include("Accessibility and content notes", "Interpreted", "From the production, on every date: Haze or fog")

    # Buyers: one line, a pop-up, labels on the date, the guide.
    listing
    get tickets_event_path(org: "starsandgarters", event: production.public_key)
    expect(response).to have_http_status(:ok)
    expect(response.body).to include("Interpreted")
    get tickets_event_path(org: "starsandgarters", event: listing.slug)
    expect(response.body).to include("Accessibility", "Step-free entrance", "2 wheelchair spaces", "Before you come", "Haze or fog", "Interpreted (ASL)",
                                     tickets_access_guide_path(org: "starsandgarters", room: room.id), "access@lodge.example")
    expect(response.body).not_to include("compliant")
    # The page itself carries one small button with a wheelchair; the list of features is in the pop-up only.
    page = Nokogiri::HTML(response.body)
    expect(page.at_css("[data-access-button] button").text.squish).to eq("Accessibility")
    expect(page.at_css("[data-access-button] button svg")).to be_present
    expect(page.at_css("#access-#{show.id}").text.squish).to include("Step-free entrance", "2 wheelchair spaces", "Assistive listening (loop or headsets): Headsets at the bar")
    page.at_css("#access-#{show.id}").remove
    expect(page.at_css("[data-access-button]").parent.text).not_to include("Step-free entrance")

    get tickets_access_guide_path(org: "starsandgarters", room: room.id)
    expect(response).to have_http_status(:ok)
    # A location's only room goes by the location's name (Tim, 2026-11-18).
    expect(response.body).to include("Getting to The Lodge", "2 wheelchair spaces", "Front left, level with the stage", "Headsets at the bar", "Ask us", "access@lodge.example")
    expect(response.body).not_to include("Accessible restroom for guests")
  end

  it "shows a No that has a note on the guide, and gives the guide the organization's own heading and words" do
    location.access_answers.create!(feature_key: "step_free_entry", answer: "yes")
    location.access_answers.create!(feature_key: "lift", answer: "no", note: "Venue is just one floor")
    location.access_answers.create!(feature_key: "quiet_room", answer: "no")
    second = location.location_spaces.create!(name: "Rouge Room", capacity: 40)

    get tickets_access_guide_path(org: "starsandgarters", room: second.id)
    guide = Nokogiri::HTML(response.body)
    expect(guide.at_css("h1").text).to eq("Getting to Rouge Room")
    expect(guide.text.squish).to include("#{AccessFeatures::BY_KEY['lift'].label} · Venue is just one floor No")
    expect(guide.text).not_to include(AccessFeatures::BY_KEY["quiet_room"].label)
    expect(guide.at_css("[data-access-guide-intro]")).to be_nil

    # The location's own words are for every room there.
    get manage_location_access_path(location)
    expect(Nokogiri::HTML(response.body).at_css("[data-access-guide-words]").parent.text.squish).to include("The guide's own words", 'Empty, the heading is "Getting to The Lodge".')
    patch manage_location_access_path(location), params: { facts: "1", location: {
      access_guide_title: "Accessibility at The Lodge", access_guide_intro: "Everyone is welcome here.\n\nTell us what you need.",
      access_guide_closing: "Street parking on Clark. <b>Ring the bell.</b>"
    } }
    expect(response).to redirect_to(manage_location_access_path(location))
    get tickets_access_guide_path(org: "starsandgarters", room: second.id)
    guide = Nokogiri::HTML(response.body)
    expect(guide.at_css("h1").text).to eq("Accessibility at The Lodge")
    expect(guide.css("[data-access-guide-intro] p").map(&:text)).to eq([ "Everyone is welcome here.", "Tell us what you need." ])
    expect(guide.at_css("[data-access-guide-closing]").text.squish).to eq("Street parking on Clark. Ring the bell.")
    expect(response.body).not_to include("Getting to")

    # A room's own heading replaces its location's, for that room only.
    get manage_location_space_access_path(location, second)
    expect(Nokogiri::HTML(response.body).at_css("[data-access-guide-words]").text.squish).to include('Empty, the heading is "Accessibility at The Lodge".')
    patch manage_location_space_access_path(location, second), params: { facts: "1", location_space: { access_guide_title: "Visiting the Rouge Room" } }
    get tickets_access_guide_path(org: "starsandgarters", room: second.id)
    guide = Nokogiri::HTML(response.body)
    expect(guide.at_css("h1").text).to eq("Visiting the Rouge Room")
    expect(guide.at_css("[data-access-guide-intro]").text).to include("Everyone is welcome here.")
    get tickets_access_guide_path(org: "starsandgarters", room: room.id)
    expect(Nokogiri::HTML(response.body).at_css("h1").text).to eq("Accessibility at The Lodge")
  end

  it "takes a buyer's access needs at checkout, shows them to the door and box office only, puts the guide on the email, and purges them after the show" do
    location.access_answers.create!(feature_key: "step_free_entry", answer: "yes")
    date_general = listing.ticket_tiers.find_by!(source_tier_id: general.id)
    order = TicketCheckout.start!(listing: listing, quantities: { date_general.id.to_s => "2" })
    get tickets_checkout_path(token: order.token)
    expect(response.body).to include("Any access needs for your visit?", "A step-free route in", "Someone to meet us at the door")
    expect(response.body).not_to include("see the interpreter")

    order.update_columns(created_at: 1.minute.ago)
    intent = Stripe::PaymentIntent.construct_from(id: "pi_access", client_secret: "pi_access_secret", amount: order.card_cents, status: "requires_payment_method")
    allow(Stripe::PaymentIntent).to receive(:create).and_return(intent)
    post tickets_checkout_pay_path(token: order.token), params: { buyer_name: "Bella Swan", buyer_email: "bella@example.com",
                                                                 access_request_keys: [ "", "step_free", "meet_at_door" ], access_note: " Aisle, please " }, as: :json
    expect(response).to have_http_status(:ok)
    request = order.reload.access_request
    expect(request.request_keys).to eq(%w[step_free meet_at_door])
    expect(request.words).to eq("step-free route, meet at the door, Aisle, please")
    get tickets_checkout_path(token: order.token)
    expect(response.body).to include("Access needs: step-free route, meet at the door, Aisle, please · Change")

    perform_enqueued_jobs { TicketOrderSettlement.settle!(order, payment_intent_id: "pi_access") }
    confirmation = ActionMailer::Base.deliveries.find { |m| m.to == [ "bella@example.com" ] }
    expect(confirmation.html_part.body.to_s).to include("Your visit:", "Step-free entrance", "/tickets/starsandgarters/access/#{room.id}")
    expect(TicketPdf.new(order).render.bytesize).to be > 1000

    # The box office and the door see it; the public order page doesn't repeat it.
    get manage_ticket_orders_path(listing_id: listing.id)
    expect(response.body).to include(">Access<")
    travel_to(show.date_and_time - 2.hours) do
      get door_path(listing)
      expect(response.body).to include("Access needs tonight", "Bella Swan", "step-free route, meet at the door")
      post door_check_in_path(listing), params: { code: order.tickets.first.code }, as: :json
      expect(response.parsed_body["access"]).to eq("step-free route, meet at the door, Aisle, please")
    end
    get tickets_order_path(token: order.token)
    expect(response.body).not_to include("Aisle, please")

    # Gone a month after the show.
    travel_to(show.date_and_time + 29.days) { PurgeAccessRequestsJob.perform_now }
    expect(TicketOrderAccessRequest.exists?(request.id)).to be(true)
    travel_to(show.date_and_time + 31.days) { PurgeAccessRequestsJob.perform_now }
    expect(TicketOrderAccessRequest.exists?(request.id)).to be(false)
  end

  # Accessibility plan §4, the general admission part: on a date sold by count, places for
  # wheelchair users and their companions stay out of general sale until the
  # rest of the date is sold, and are requested from the date's own page.
  it "holds places for wheelchair users on a date sold by count, sells them from the date's page, and lets them go when the rest is sold" do
    general.update!(quantity: 10)
    room.update!(wheelchair_spaces: 2, wheelchair_spaces_note: "Front left, level with the stage")
    listing
    get manage_edit_production_ticketing_path(production, section: "seating")
    expect(response.body).to include("Places held for wheelchair users", "The room's accessibility page lists 2 wheelchair spaces.")
    patch manage_update_production_ticketing_path(production, section: "seating"),
          params: { access_card: "1", production_ticketing: { hold_access_places: "1", access_wheelchair_places: "2", access_companion_places: "2" } }
    expect(flash[:notice]).to eq("Each date sold by count holds 2 wheelchair spaces and 2 companion places.")
    fresh = -> { TicketListing.find(listing.id) }
    date_tier = listing.ticket_tiers.find_by!(source_tier_id: general.id)
    expect(fresh.call).to have_attributes(access_wheelchair_places: 2, access_companion_places: 2)
    expect(fresh.call.inventory.remaining).to eq(6)
    expect(fresh.call.inventory.access_kept).to eq(4)

    get tickets_event_path(org: "starsandgarters", event: listing.slug)
    expect(response.body).to include("Need a wheelchair space?", "2 wheelchair spaces are held for this date: front left, level with the stage.", "We do not ask for proof.")

    # Two wheelchair spaces when one is asked for with four companions: refused in plain words.
    post tickets_start_checkout_path(org: "starsandgarters", event: listing.slug), params: { access: { wheelchair: 1, companion: 4 }, access_tier: date_tier.id }
    expect(flash[:alert]).to eq("Up to 3 companions can sit with each wheelchair space.")
    post tickets_start_checkout_path(org: "starsandgarters", event: listing.slug), params: { access: { wheelchair: 1, companion: 1 }, access_tier: date_tier.id }
    order = TicketOrder.order(:id).last
    expect(response).to redirect_to(tickets_checkout_path(token: order.token))
    expect(order.tickets.order(:id).map(&:access_place)).to eq(%w[wheelchair companion])
    expect(order.tickets.order(:id).first.seat_label).to eq("Wheelchair space · Front left, level with the stage")
    order.update!(buyer_name: "Wren Wheeler", buyer_email: "wren@example.com")
    TicketOrderSettlement.settle!(order, payment_intent_id: "pi_access")
    # Their two places are taken; the other two are still kept, so six are on general sale.
    expect(fresh.call.inventory).to have_attributes(remaining: 6, access_kept: 2)
    expect(fresh.call.inventory.access_left("wheelchair")).to eq(1)
    post tickets_start_checkout_path(org: "starsandgarters", event: listing.slug), params: { access: { wheelchair: 2 }, access_tier: date_tier.id }
    expect(flash[:alert]).to eq("Only 1 wheelchair space is left for this date.")

    get manage_ticket_listing_path(listing)
    expect(Nokogiri::HTML(response.body).at_css("[data-access-held]").text.squish)
      .to include("2 wheelchair spaces and 2 companion places are held on this date, and 2 are taken.", "The rest go on sale to everyone when every other ticket is sold.", "Let them go to everyone")

    # General sale cannot reach into the kept places, and takes them once everything else is sold.
    expect { TicketCheckout.start!(listing: fresh.call, quantities: { date_tier.id.to_s => "7" }) }.to raise_error(TicketCheckout::Error, /aren't enough seats/)
    rest = TicketCheckout.start!(listing: fresh.call, quantities: { date_tier.id.to_s => "6" })
    rest.update!(buyer_name: "Gene Ral", buyer_email: "gene@example.com")
    TicketOrderSettlement.settle!(rest, payment_intent_id: "pi_rest")
    expect(fresh.call.inventory).to have_attributes(remaining: 2, access_kept: 0)
    expect(fresh.call.inventory.sold_out?).to be(false)

    # A date listed later holds the same places; the box office can let a date's places go by hand.
    later = create(:show, production: production, location: location, location_space: room, date_and_time: 25.days.from_now.change(hour: 19))
    ProductionTicketingDates.sync!(setup.reload)
    late = TicketListing.find_by!(show: later)
    expect(late.inventory).to have_attributes(remaining: 6, access_kept: 4)
    post manage_ticket_listing_seat_access_path(late)
    expect(response).to redirect_to(manage_ticket_listing_path(late))
    expect(TicketListing.find(late.id).inventory).to have_attributes(remaining: 10, access_kept: 0)

    # Switched off, nothing is held anywhere.
    patch manage_update_production_ticketing_path(production, section: "seating"), params: { access_card: "1", production_ticketing: { hold_access_places: "0" } }
    expect(fresh.call).to have_attributes(access_wheelchair_places: nil, access_companion_places: nil)
    expect(BooksReconciliation.check(org)).to eq([])
  end
end
