# frozen_string_literal: true

require "rails_helper"

# A running order in segments (Tim, 2026-12-18: "what I think we need are
# segments ... people are there from eight to ten, and then other people are
# there from 10 to 12"). The order is always numbered. A date's segment has
# hours, and either everyone in it is needed for those hours or each act has
# a time. A production's order has segments by name; a date copies them.
RSpec.describe "Running order segments", type: :request do
  let(:password) { "Password123!" }
  let(:owner) { create(:user, password: password) }
  let!(:org) { create(:organization, :pro, owner: owner) }
  let!(:owner_role) { create(:organization_role, :manager, user: owner, organization: org) }
  let(:production) { create(:production, organization: org, casting_mode: "act_based", casting_setup_completed: true) }
  let!(:host) { create(:role, production: production, name: "Host", position: 0, standing: true) }
  let!(:magic) { create(:role, production: production, name: "Magic", position: 1) }
  let!(:song) { create(:role, production: production, name: "Song", position: 2) }
  let!(:clown) { create(:role, production: production, name: "Clown", position: 3) }
  let(:night) { 2.weeks.from_now.change(hour: 20, min: 0) }
  let(:show) { create(:show, production: production, date_and_time: night, duration_minutes: 240) }
  let(:other_production) { create(:production, organization: org, name: "What A Year!") }
  let(:ada) { create(:person, name: "Ada Lark", user: create(:user)).tap { |p| org.people << p } }

  before { post handle_signin_path, params: { email_address: owner.email_address, password: password } }

  def page = Nokogiri::HTML(response.body)
  def act(name) = show.reload.available_roles.find_by!(name: name)
  def order_names(owner) = owner.reload.order_segments.map { |segment| [ segment.label, segment.roles.reorder(:position).map(&:name) ] }

  def split_the_date
    show
    post manage_casting_show_order_segments_path(production, show), params: { segment: { name: "Late", starts_at: "22:00", ends_at: "00:00" } }
    patch manage_update_casting_show_role_path(production, show, act("Clown")), params: { role: { order_segment_id: show.order_segments.last.id } }, xhr: true
    show.reload.order_segments.to_a
  end

  # The running order is changed on the cast page itself (Tim, 2026-12-20).
  it "shows no segment until a second is added, then splits the order in two" do
    get manage_casting_show_cast_path(production, show)
    expect(page.css("[data-board-rows] [data-segment]")).to be_empty
    # One Add button opens a menu of the five things, and nothing says "Done editing"
    expect(page.css("[data-order-add] [role='menu'] [role='menuitem']").map { |item| item.text.squish }).to eq([ "An act", "A show role", "A show", "An intermission", "A segment" ])
    expect(response.body).not_to include("Done editing")

    early, late = split_the_date
    # The first starts when the date does and ends when the second starts
    expect([ early.hours, late.hours, early.own_times?, late.own_times? ]).to eq([ "8:00 to 10:00 PM", "10:00 PM to 12:00 AM", false, false ])
    expect(order_names(show)).to eq([ [ "Segment 1", %w[Magic Song] ], [ "Late", %w[Clown] ] ])
    expect(act("Host").order_segment_id).to be_nil # a show role is for the whole date

    get manage_casting_show_cast_path(production, show)
    headings = page.css("[data-board-rows] [data-segment]").map { |one| one.at_css("h3").text }
    expect(headings).to eq([ "Segment 1", "Late" ])
    # No toggle on a heading: the choice is in its menu, with moving it
    expect(page.at_css("[data-segment='#{late.id}']").text).to include("Give each act a time", "Change the name or hours", "Move up", "Remove this segment")
    expect(page.css("[data-segment-timed]")).to be_empty
    # The numbers run on through the segments
    names = show.available_roles.to_h { |role| [ role.id.to_s, role.name ] }
    numbers = page.css("[data-board-rows] [data-order-role]").map { |row| [ names[row["data-order-role"]], row.at_css("span.text-pink-600")&.text.to_s.strip ] }
    expect(numbers).to eq([ [ "Host", "" ], [ "Magic", "1" ], [ "Song", "2" ], [ "Clown", "3" ] ])
  end

  it "tells everyone in a segment its hours, or each act its own time" do
    early, late = split_the_date
    create(:show_person_role_assignment, show: show, role: act("Magic"), assignable: ada)
    create(:show_person_role_assignment, show: show, role: act("Clown"), assignable: ada)

    night_of = SpotTimes.night(show.reload, ada)
    expect(night_of.parts.map { |part| [ part[:role].name, part[:words], part[:shared] ] }).to eq([ [ "Magic", "8:00 to 10:00 PM", true ], [ "Clown", "10:00 PM to 12:00 AM", true ] ])

    # Each act in Late has a time: only that segment gains time fields
    patch manage_casting_show_order_segment_path(production, show, late), params: { segment: { own_times: "1" } }
    patch manage_update_casting_show_role_path(production, show, act("Clown")), params: { role: { starts_at: "22:20" } }, xhr: true
    get manage_casting_show_cast_path(production, show)
    expect(page.at_css("[data-segment='#{late.id}'] [data-segment-timed]").text).to eq("Each act has a time")
    # Only Clown's time is changed from its menu
    expect(page.at_css("[data-order-role='#{act('Clown').id}']").text).to include("Change the name, the time, or who can fill it")
    expect(page.at_css("[data-order-role='#{act('Magic').id}']").text).to include("Change the name or who can fill it")

    night_of = SpotTimes.night(show.reload, ada)
    expect(night_of.parts.map { |part| [ part[:role].name, part[:words], part[:shared] ] }).to eq([ [ "Magic", "8:00 to 10:00 PM", true ], [ "Clown", "10:20 PM", false ] ])

    get manage_casting_show_cast_path(production, show)
    expect(page.css("[data-board-rows] [data-segment]").map { |one| [ one.at_css("h3").text, one.at_css("[data-segment-hours]")&.text, one.at_css("[data-segment-timed]")&.text ] }).to eq(
      [ [ "Segment 1", "8:00 to 10:00 PM", nil ], [ "Late", "10:00 PM to 12:00 AM", "Each act has a time" ] ]
    )
    # Tim, 2026-12-20: "'Everyone is needed' isn't necessary"
    expect(response.body).not_to include("Everyone is needed for these hours</span>")
    expect(early.reload.own_times?).to be(false)
  end

  # Tim, 2026-12-18: "If I have two segments, how do I add an item to each of
  # the segments ... when I moved things from one segment to another, it kind
  # of like messed up the ... numbering. It should honor its number."
  it "adds into a segment from its own Add, and a moved row keeps its place in the numbering" do
    early, late = split_the_date
    get manage_casting_show_cast_path(production, show)
    adds = page.css("[data-segment='#{early.id}'] [data-segment-add] [role='menu'] [role='menuitem']").map { |item| item.text.squish }
    expect(adds).to eq([ "An act", "A show role", "A show", "An intermission" ])
    # In segments, the foot has two plain buttons for what is in none, and no menu
    expect(page.css("[data-order-foot] > button, [data-order-foot] > a").map { |button| button.text.squish }).to eq([ "Add a show role", "Add a segment" ])
    # Every segment is in one list, so a row can be dragged or moved across a heading
    expect(page.css("[data-board-rows] form [data-reorderable-target='list']").size).to eq(2)
    expect(page.at_css("[data-segment='#{late.id}'][data-drop-only]")).to be_present

    post manage_create_casting_show_role_path(production, show), params: { role: { name: "Intermission", category: "break", order_segment_id: early.id } }, xhr: true
    expect(order_names(show)).to eq([ [ "Segment 1", %w[Magic Song Intermission] ], [ "Late", %w[Clown] ] ])

    # "Move to" a later segment: first there. To an earlier one: last there.
    patch manage_update_casting_show_role_path(production, show, act("Intermission")), params: { role: { order_segment_id: late.id } }, xhr: true
    expect(order_names(show)).to eq([ [ "Segment 1", %w[Magic Song] ], [ "Late", %w[Intermission Clown] ] ])
    patch manage_update_casting_show_role_path(production, show, act("Clown")), params: { role: { order_segment_id: early.id } }, xhr: true
    expect(order_names(show)).to eq([ [ "Segment 1", %w[Magic Song Clown] ], [ "Late", %w[Intermission] ] ])

    # A row dragged across a heading: the page sends the order and each row's segment
    ids = %w[Host Magic Intermission Song Clown].map { |name| act(name).id }
    segments = { act("Magic").id => early.id, act("Intermission").id => early.id, act("Song").id => late.id, act("Clown").id => late.id }
    post manage_reorder_casting_show_roles_path(production, show), params: { role_ids: ids, segments: segments }, xhr: true
    expect(order_names(show)).to eq([ [ "Segment 1", %w[Magic Intermission] ], [ "Late", %w[Song Clown] ] ])
    expect(act("Host").order_segment_id).to be_nil

    # A segment's menu answers the page's own script, and the board draws itself again
    patch manage_casting_show_order_segment_path(production, show, late), params: { segment: { own_times: "1" } }, xhr: true
    expect(response).to have_http_status(:no_content)
    get manage_casting_show_board_path(production, show), xhr: true
    expect(Nokogiri::HTML(response.parsed_body["roles_html"]).at_css("[data-segment='#{late.id}'] [data-segment-timed]")).to be_present

    # A segment moved down takes its acts with it, and back up again
    patch manage_casting_show_order_segment_path(production, show, early), params: { segment: { move: "down" } }, xhr: true
    expect(order_names(show)).to eq([ [ "Late", %w[Song Clown] ], [ "Segment 2", %w[Magic Intermission] ] ])
    expect(show.reload.available_roles.reject(&:standing?).map(&:name)).to eq(%w[Song Clown Magic Intermission])
    patch manage_casting_show_order_segment_path(production, show, early), params: { segment: { move: "up" } }, xhr: true
    expect(order_names(show)).to eq([ [ "Segment 1", %w[Magic Intermission] ], [ "Late", %w[Song Clown] ] ])
  end

  # Tim, 2026-12-18: "A show role should be default cover the entire show,
  # but you can select a segment to put it in."
  it "has a show role cover the whole show, or only the segment it is put in" do
    early, late = split_the_date
    create(:show_person_role_assignment, show: show, role: act("Host"), assignable: ada)
    expect(SpotTimes.night(show.reload, ada).parts.map { |part| part[:words] }).to eq([ nil ])

    patch manage_update_casting_show_role_path(production, show, act("Host")), params: { role: { order_segment_id: late.id } }, xhr: true
    expect(act("Host").order_segment_id).to eq(late.id)
    expect(show.reload.available_roles.map(&:name)).to eq(%w[Magic Song Clown Host])
    expect(SpotTimes.night(show, ada).parts.map { |part| [ part[:words], part[:shared] ] }).to eq([ [ "10:00 PM to 12:00 AM", true ] ])

    get manage_casting_show_cast_path(production, show)
    row = page.at_css("[data-order-role='#{act('Host').id}']")
    expect(row.text).to include("Cover the whole show", "Move to Segment 1")
    expect(row.at_css("span.text-pink-600")&.text.to_s.strip).to eq("") # still no number

    patch manage_update_casting_show_role_path(production, show, act("Host")), params: { role: { order_segment_id: "" } }, xhr: true
    expect(act("Host").order_segment_id).to be_nil
    expect(show.reload.available_roles.map(&:name)).to eq(%w[Host Magic Song Clown])
    expect(early.reload.roles.map(&:name)).to eq(%w[Magic Song])
  end

  it "puts a show in a segment as a numbered spot, with the show's own time left alone" do
    guest = create(:show, production: other_production, date_and_time: night.change(hour: 20, min: 30), duration_minutes: 30)
    early, _late = split_the_date
    post manage_casting_show_order_add_show_path(production, show), params: { guest_show_id: guest.id, after: act("Magic").id }

    spot = show.reload.available_roles.find_by!(guest_show_id: guest.id)
    expect(spot.order_segment_id).to eq(early.id)
    expect(show.available_roles.reject(&:standing?).map(&:name)).to eq([ "Magic", spot.name, "Song", "Clown" ])
    expect(Role.lineup_numbers_for(show.available_roles.to_a)[spot.id]).to eq(2)
    expect(SpotTimes.words(spot)).to eq("8:30 to 9:00 PM")
    expect(guest.reload.date_and_time).to eq(night.change(hour: 20, min: 30))
  end

  it "joins a removed segment's acts to the one before, and the last one left is no segment" do
    _early, late = split_the_date
    patch manage_casting_show_order_segment_path(production, show, show.order_segments.first), params: { segment: { own_times: "1" } }
    delete manage_casting_show_order_segment_path(production, show, late)

    expect(show.reload.order_segments).to be_empty
    expect(show.order_by_times?).to be(true) # the segment that was left gave each act a time
    expect(show.available_roles.map(&:name)).to eq(%w[Host Magic Song Clown])
  end

  it "keeps a spot for a show in a production's order, and each date chooses its own show there" do
    post manage_casting_order_add_show_path(production)
    spot = production.roles.reload.last
    expect([ spot.name, spot.show_to_choose?, spot.break? ]).to eq([ "Show", true, true ])

    get manage_casting_order_path(production)
    row = page.at_css("[data-role-order] [data-role-id='#{spot.id}']")
    expect(row.text.squish).to include("Show", "Chosen on each date")
    expect(row.text).not_to include("Choose the show")

    theirs = show.available_roles.find_by!(name: "Show")
    expect([ theirs.show_to_choose?, Role.lineup_numbers_for(show.available_roles.to_a)[theirs.id] ]).to eq([ true, 4 ])
    get manage_casting_show_cast_path(production, show)
    expect(page.at_css("[data-order-role='#{theirs.id}']").text).to include("Choose a show")
  end

  # Tim, 2026-12-18: a date that "hasn't been cast yet ... doesn't show my
  # new starting running order."
  it "carries a change to the production's order to coming dates with nobody cast, and leaves the others" do
    cast_date = create(:show, production: production, date_and_time: night + 1.day)
    create(:show_person_role_assignment, show: cast_date, role: cast_date.available_roles.find_by!(name: "Magic"), assignable: ada)
    own_date = create(:show, production: production, date_and_time: night + 2.days)
    post manage_create_casting_show_role_path(production, own_date), params: { role: { name: "Juggling", category: "performing" } }, xhr: true
    show

    post manage_create_casting_role_path(production), params: { role: { name: "Finale", category: "performing" } }, xhr: true
    post manage_casting_order_segments_path(production), params: { segment: { name: "Second half" } }

    expect(show.reload.available_roles.map(&:name)).to eq(%w[Host Magic Song Clown Finale])
    expect(show.order_segments.map(&:label)).to eq([ "Segment 1", "Second half" ])
    expect(cast_date.reload.available_roles.map(&:name)).to eq(%w[Host Magic Song Clown])
    expect(own_date.reload.available_roles.map(&:name)).to eq(%w[Host Magic Song Clown Juggling])
  end

  it "lets a production's order have segments by name, which a new date copies" do
    post manage_casting_order_segments_path(production), params: { segment: { name: "Second half", starts_at: "22:00" } }
    patch manage_update_casting_role_path(production, clown), params: { role: { order_segment_id: production.order_segments.last.id } }, xhr: true
    expect(order_names(production)).to eq([ [ "Segment 1", %w[Magic Song] ], [ "Second half", %w[Clown] ] ])
    expect(production.order_segments.map(&:hours)).to eq([ nil, nil ]) # hours are a date's

    get manage_casting_order_path(production)
    card = page.at_css("[data-role-order]")
    expect(card.css("[data-segment] > div > h3").map(&:text)).to eq([ "Segment 1", "Second half" ])
    expect(card.text).not_to include("Give each act a time")
    expect(card.css("[data-row-times]")).to be_empty

    expect(order_names(show)).to eq([ [ "Segment 1", %w[Magic Song] ], [ "Second half", %w[Clown] ] ])
    expect(show.order_segments.map(&:production_id)).to eq([ nil, nil ])
  end
end
