# frozen_string_literal: true

require "rails_helper"

# A show inside a show, and times (Tim, 2026-12-18): a spot in a date's
# order can hold a show of its own, which is never cast here; a spot can say
# when it goes on; and a cast person can have their own call time.
RSpec.describe "A show inside a show, and times", type: :request do
  include ActiveJob::TestHelper

  let(:password) { "Password123!" }
  let(:owner) { create(:user, password: password) }
  let!(:org) { create(:organization, :pro, owner: owner) }
  let!(:owner_role) { create(:organization_role, :manager, user: owner, organization: org) }
  let(:production) { create(:production, organization: org, casting_mode: "act_based", casting_setup_completed: true) }
  let!(:magic) { create(:role, production: production, name: "Magic", position: 0) }
  let(:night) { 2.weeks.from_now.change(hour: 19, min: 30) }
  let(:show) { create(:show, production: production, date_and_time: night, duration_minutes: 390) }
  let(:other_production) { create(:production, organization: org, name: "What A Year!") }
  let!(:guest) { create(:show, production: other_production, date_and_time: night.change(hour: 20, min: 15), duration_minutes: 30) }
  let(:ada) { create(:person, name: "Ada Lark", user: create(:user)).tap { |p| org.people << p } }
  let(:bo) { create(:person, name: "Bo Finch", user: create(:user)).tap { |p| org.people << p } }

  before do
    create(:talent_pool_membership, talent_pool: production.talent_pool, member: ada)
    show
    post handle_signin_path, params: { email_address: owner.email_address, password: password }
  end

  def page = Nokogiri::HTML(response.body)
  def act(name) = show.reload.available_roles.find_by!(name: name)

  it "puts a show in the order as a spot nobody is cast in" do
    get manage_casting_show_cast_path(production, show)
    expect(page.at_css("#guest-show-sheet").text.squish).to include("Add a show", "What A Year!", "8:15 PM to 8:45 PM", "Where it goes in the running order")

    post manage_casting_show_order_add_show_path(production, show), params: { guest_show_id: guest.id }
    spot = show.reload.available_roles.find_by!(guest_show_id: guest.id)
    expect(spot).to be_break
    expect(spot.name).to be_present

    # It is full without anyone in that spot
    create(:show_person_role_assignment, show: show, role: act("Magic"), assignable: ada)
    expect(show.reload).to be_fully_cast

    create(:show_person_role_assignment, show: guest, role: create(:role, production: other_production, name: "Host"), assignable: bo)
    get manage_casting_show_cast_path(production, show)
    # On the left, "Show" and its time; on the right, the show's own name, and
    # nobody in it (Tim, 2026-12-20)
    row = page.at_css("[data-guest-show='#{guest.id}']").text.squish
    expect(row).to include("Show", guest.display_name)
    expect(row).not_to include("Existing show", "In it:", "Bo Finch")
    expect(page.at_css("[data-role-heading='#{spot.id}']").text.squish).to include("8:15 to 8:45 PM")

    # Renamed, it reads the show's new name everywhere it's listed
    guest.update!(secondary_name: "Laugh-Along, Live!")
    get manage_casting_show_cast_path(production, show)
    expect(page.at_css("[data-guest-show='#{guest.id}'] [data-guest-show-name]").text.squish).to eq("Laugh-Along, Live!")
    expect(page.at_css("#guest-show-after").text).to include("After Laugh-Along, Live!")
    # Its production's name goes under a name of its own, with the
    # production's picture where a face goes; named for its production, the
    # name is said once (Tim, 2026-12-21)
    placed = page.at_css("[data-guest-show='#{guest.id}']")
    expect(placed.at_css("[data-guest-show-production]").text.squish).to eq(other_production.name)
    expect(placed.at_css("[data-guest-show-picture]")).to be_present
    guest.update!(secondary_name: other_production.name.upcase)
    get manage_casting_show_cast_path(production, show)
    expect(page.at_css("[data-guest-show='#{guest.id}'] [data-guest-show-production]")).to be_nil
    guest.update!(secondary_name: "Laugh-Along, Live!")

    # A show that is not on during it cannot be placed
    elsewhere = create(:show, production: other_production, date_and_time: night + 3.days)
    expect { post manage_casting_show_order_add_show_path(production, show), params: { guest_show_id: elsewhere.id } }.not_to change(Role, :count)
  end

  it "goes where it is put: first, after a spot, or by its time" do
    post manage_create_casting_show_role_path(production, show), params: { role: { name: "Clown", category: "performing" } }, xhr: true
    patch manage_update_casting_show_role_path(production, show, magic), params: { role: { starts_at: "19:45", ends_at: "20:00" } }, xhr: true
    patch manage_update_casting_show_role_path(production, show, act("Clown")), params: { role: { starts_at: "21:00", ends_at: "" } }, xhr: true

    # Numbered, it goes where it is put
    post manage_casting_show_order_add_show_path(production, show), params: { guest_show_id: guest.id, after: "first" }
    expect(show.reload.available_roles.first.guest_show_id).to eq(guest.id)

    # By times, the order sorts itself: 7:45, the 8:15 show, 9:00
    patch manage_casting_show_order_times_path(production, show), params: { own_times: "1" }
    expect(show.reload.available_roles.map(&:spot_title)).to eq([ "Magic", guest.display_name, "Clown" ])

    # A time changed later moves its spot
    patch manage_update_casting_show_role_path(production, show, act("Clown")), params: { role: { starts_at: "19:00" } }, xhr: true
    expect(show.reload.available_roles.map(&:name).first).to eq("Clown")

    get manage_casting_show_cast_path(production, show)
    # Each act's time is changed from its menu; the show keeps its own
    expect(page.css("[data-order-role]").count { |row| row.text.include?("Change the name, the time, or who can fill it") }).to eq(2)
    expect(page.at_css("[data-board-bar]").text.squish).to include("Use the production’s running order again")
  end

  it "keeps a spot for a show not chosen yet, and takes the show later" do
    post manage_casting_show_order_add_show_path(production, show), params: { guest_show_id: "later", starts_at: "20:15", ends_at: "20:45" }
    spot = show.reload.available_roles.find_by!(name: "Show")
    expect([ spot.show_to_choose?, spot.break?, SpotTimes.words(spot) ]).to eq([ true, true, "8:15 to 8:45 PM" ])

    get manage_casting_show_cast_path(production, show)
    expect(page.at_css("[data-guest-show='to-choose']").text.squish).to include("Show", "Choose a show")

    # Beside the cast, where the people who can fill a spot are drawn
    get manage_casting_show_show_choices_path(production, show, slot: spot.id), xhr: true
    expect(page.at_css("[data-show-choices]").text.squish).to include("Choose a show", "8:15 to 8:45 PM", "What A Year!")
    expect(page.css("[data-show-choice]").size).to eq(1)

    post manage_casting_show_order_add_show_path(production, show), params: { guest_show_id: guest.id, slot: spot.id, return_to: "cast" }
    expect(response).to redirect_to(manage_casting_show_cast_path(production, show))
    expect([ spot.reload.guest_show_id, spot.show_to_choose?, spot.spot_title, spot.starts_minute ]).to eq([ guest.id, false, guest.display_name, nil ])
  end

  # Tim, 2026-12-18: "there won't be a choice on the Casting settings anymore
  # for timed or in order ... get rid of the setting for call times. Put
  # that at the individual level on the show."
  it "has no setting for times or call times: both are chosen on the date itself" do
    get manage_casting_settings_path(production)
    expect(page.css("[data-settings-card='order-times'], [data-settings-card='call-times']")).to be_empty
    get manage_casting_show_settings_path(production, show)
    expect(page.css("[data-settings-card='order-times'], [data-settings-card='call-times']")).to be_empty

    # Anyone cast can be given a call time, with nothing enabled first
    create(:show_person_role_assignment, show: show, role: act("Magic"), assignable: ada)
    get manage_casting_show_cast_path(production, show)
    expect(page.at_css("[data-spot][data-person-id='#{ada.id}']").text).to include("Set call time")

    # Whether each act has a time is in the running order's own menu, on the cast page
    expect(page.at_css("[data-board-bar]").text).to include("Give each act a time")
    patch manage_casting_show_order_times_path(production, show), params: { own_times: "1" }
    expect(response).to redirect_to(manage_casting_show_cast_path(production, show))
    expect([ show.reload.order_by_times?, production.reload.order_by_times? ]).to eq([ true, false ])
    get manage_casting_show_cast_path(production, show)
    expect(page.at_css("[data-board-bar]").text).to include("Don’t give each act a time")
    expect(page.at_css("[data-order-role='#{act('Magic').id}']").text).to include("Change the name, the time, or who can fill it")
  end

  it "swaps the times of two spots that are swapped, and keeps a spot's length" do
    show.update!(order_by_times: true)
    post manage_create_casting_show_role_path(production, show), params: { role: { name: "Clown", category: "performing" } }, xhr: true
    post manage_create_casting_show_role_path(production, show), params: { role: { name: "Song", category: "performing" } }, xhr: true
    patch manage_update_casting_show_role_path(production, show, act("Magic")), params: { role: { starts_at: "19:30", ends_at: "19:50" } }, xhr: true
    patch manage_update_casting_show_role_path(production, show, act("Clown")), params: { role: { starts_at: "19:45" } }, xhr: true
    patch manage_update_casting_show_role_path(production, show, act("Song")), params: { role: { starts_at: "20:00" } }, xhr: true

    # A new start alone keeps the length
    patch manage_update_casting_show_role_path(production, show, act("Magic")), params: { role: { starts_at: "19:25" } }, xhr: true
    expect(SpotTimes.words(act("Magic"))).to eq("7:25 to 7:45 PM")

    # Clown and Song swapped: each takes the other's time
    post manage_reorder_casting_show_roles_path(production, show), params: { role_ids: [ act("Magic").id, act("Song").id, act("Clown").id ] }, xhr: true
    expect(show.reload.available_roles.map { |role| [ role.name, SpotTimes.words(role) ] }).to eq([ [ "Magic", "7:25 to 7:45 PM" ], [ "Song", "7:45 PM" ], [ "Clown", "8:00 PM" ] ])

    # A spot with no time, after one with a length, stays without a time
    post manage_create_casting_show_role_path(production, show), params: { role: { name: "Finale", category: "performing" } }, xhr: true
    post manage_reorder_casting_show_roles_path(production, show), params: { role_ids: [ act("Song").id, act("Magic").id, act("Clown").id, act("Finale").id ] }, xhr: true
    post manage_reorder_casting_show_roles_path(production, show), params: { role_ids: [ act("Song").id, act("Clown").id, act("Magic").id, act("Finale").id ] }, xhr: true
    expect([ SpotTimes.words(act("Magic")), act("Finale").starts_minute ]).to eq([ "8:05 to 8:25 PM", nil ])
    post manage_reorder_casting_show_roles_path(production, show), params: { role_ids: [ act("Magic").id, act("Song").id, act("Clown").id, act("Finale").id ] }, xhr: true
    act("Finale").destroy!

    # Magic, 20 minutes long, moved to second: it starts at the second time, and Clown after it ends
    post manage_reorder_casting_show_roles_path(production, show), params: { role_ids: [ act("Song").id, act("Magic").id, act("Clown").id ] }, xhr: true
    expect(show.reload.available_roles.map { |role| [ role.name, SpotTimes.words(role) ] }).to eq([ [ "Song", "7:25 PM" ], [ "Magic", "7:45 to 8:05 PM" ], [ "Clown", "8:05 PM" ] ])
  end

  it "gives a linked date the same spots at its own times, and a show's spot stays one" do
    second = create(:show, production: production, date_and_time: night + 2.hours, duration_minutes: 90)
    linkage = EventLinkage.create!(production: production)
    [ show, second ].each { |one| one.update!(event_linkage: linkage) }

    patch manage_update_casting_show_role_path(production, show, magic), params: { role: { starts_at: "19:45", ends_at: "20:00" } }, xhr: true
    post manage_casting_show_order_add_show_path(production, show), params: { guest_show_id: guest.id }
    LinkedCastSync.new(show.reload).push!

    theirs = second.reload.available_roles.index_by(&:spot_title)
    expect(SpotTimes.words(theirs["Magic"])).to eq("9:45 to 10:00 PM")
    spot = theirs["Show"]
    # The 8:15 show is not on during the 9:30 date, so its spot waits for one
    expect([ spot.show_spot?, spot.show_to_choose?, spot.intermission? ]).to eq([ true, true, false ])
  end

  it "shows the show among the faces on the casting lists, in its place in the order" do
    create(:show_person_role_assignment, show: show, role: magic, assignable: ada)
    post manage_casting_show_order_add_show_path(production, show), params: { guest_show_id: guest.id }
    post manage_casting_show_order_add_show_path(production, show), params: { guest_show_id: "later", starts_at: "21:00" }

    get manage_casting_production_path(production)
    stack = page.at_css("[data-face-stack]")
    expect(stack.css("[data-front-face], [data-front-show]").map { |one| one["data-tooltip-text"] }).to eq(
      [ "Ada Lark - Magic (Act 1)", "#{guest.display_name} - a show - 8:15 to 8:45 PM" ] # a spot nobody has chosen a show for is not drawn, like a spot nobody is cast in
    )
  end

  # Tim, 2026-12-20: a date with every act cast and its show still to choose
  # said "Every spot is cast" and "11 of 11 cast".
  it "counts a spot kept for a show as open until its show is chosen" do
    create(:show_person_role_assignment, show: show, role: act("Magic"), assignable: ada)
    post manage_casting_show_order_add_show_path(production, show), params: { guest_show_id: "later", starts_at: "21:00" }
    expect(show.reload.casting_progress.values_at(:filled, :total)).to eq([ 1, 2 ])
    expect(show).not_to be_fully_cast

    get manage_casting_production_path(production)
    expect(page.at_css("[data-front-row='#{show.id}']").text.squish).to include("1 of 2")

    get manage_casting_show_cast_path(production, show)
    expect(page.text.squish).to include("1 of 2 cast")
    expect(page.css("[data-guest-show] [data-choose-show]").size).to eq(1)

    # A chosen show fills it
    spot = show.available_roles.find(&:show_to_choose?)
    spot.update!(guest_show: guest, show_spot: nil)
    expect(show.reload.casting_progress.values_at(:filled, :total)).to eq([ 2, 2 ])
    expect(show).to be_fully_cast
  end

  it "notifies a contracted show's contract only as a ticked line in the Notify window, once" do
    contract = create(:contract, organization: org)
    ContractPerson.create!(contract: contract, person: bo)
    guest.update!(space_rental: create(:space_rental, contract: contract))
    create(:show_person_role_assignment, show: show, role: magic, assignable: ada)
    post manage_casting_show_order_add_show_path(production, show), params: { guest_show_id: guest.id }
    spot = show.reload.available_roles.find_by!(guest_show_id: guest.id)

    get manage_casting_show_cast_path(production, show)
    expect(page.at_css("[data-notify-contracts]").text.squish).to include("Contracted shows in this show", "Notify Bo Finch.")
    expect(page.at_css("[data-notify-contracts] input[name='guest_spot_ids[]']")["checked"]).to be_present

    # Unticked: the cast hears, the contract does not
    expect { post manage_casting_show_notify_path(production, show), params: { assignable_keys: [ "Person:#{ada.id}" ] } }
      .not_to change { Notification.where(user: bo.user).count }
    expect(spot.reload.guest_notified_at).to be_nil

    # The cast has heard; the contract is the task, and it is sent once
    get manage_casting_show_cast_path(production, show)
    expect(page.at_css("[data-board-task='contract']").text.squish).to include("contract has not been notified")
    expect { post manage_casting_show_notify_path(production, show), params: { guest_spot_ids: [ spot.id ] } }.to change { Notification.where(user: bo.user).count }.by(1)
    expect { post manage_casting_show_notify_path(production, show), params: { guest_spot_ids: [ spot.id ] } }.not_to change(Notification, :count)
    get manage_casting_show_cast_path(production, show)
    expect(page.at_css("[data-notify-contracts], [data-board-task='contract']")).to be_nil
  end

  it "sends nothing for a show from one of the organization's own productions" do
    create(:show_person_role_assignment, show: guest, role: create(:role, production: other_production, name: "Host"), assignable: bo)
    post manage_casting_show_order_add_show_path(production, show), params: { guest_show_id: guest.id }

    expect(GuestShowNotice.pending(show.reload)).to be_empty
    get manage_casting_show_cast_path(production, show)
    expect(page.at_css("[data-notify-contracts]")).to be_nil
  end

  it "keeps when a spot goes on, and shows it on the cast page and to the performer" do
    patch manage_update_casting_show_role_path(production, show, magic), params: { role: { starts_at: "22:15", ends_at: "22:30" } }, xhr: true
    spot = act("Magic")
    expect([ spot.starts_minute, spot.ends_minute ]).to eq([ 22 * 60 + 15, 22 * 60 + 30 ])
    expect(SpotTimes.words(spot)).to eq("10:15 to 10:30 PM")

    create(:show_person_role_assignment, show: show, role: spot, assignable: ada)
    get manage_casting_show_cast_path(production, show)
    expect(page.at_css("[data-role-heading='#{spot.id}'] [data-spot-time]")).to be_nil # numbered: no times on the page
    show.update!(order_by_times: true, own_call_times: true)
    get manage_casting_show_cast_path(production, show)
    expect(page.at_css("[data-role-heading='#{spot.id}'] [data-spot-time]").text).to eq("10:15 to 10:30 PM")

    post manage_casting_show_call_time_path(production, show), params: { person_id: ada.id, call_at: "21:45" }
    expect(CastCallTime.find_by(show: show, person: ada).minute).to eq(21 * 60 + 45)
    get manage_casting_show_cast_path(production, show)
    expect(page.at_css("[data-call]").text).to eq("Call 9:45 PM")
    expect(page.at_css("[data-spot][data-person-id='#{ada.id}']").text).to include("Change call time")

    night = SpotTimes.night(show, ada)
    expect(night.call.strftime("%-l:%M %p")).to eq("9:45 PM")
    expect(night.parts.first[:words]).to eq("10:15 to 10:30 PM")

    # Empty clears it
    post manage_casting_show_call_time_path(production, show), params: { person_id: ada.id, call_at: "" }
    expect(CastCallTime.where(show: show, person: ada)).to be_empty
  end

  it "shows the performer their own time and call on their show page" do
    spot = show.available_roles.find_by!(name: "Magic")
    spot.update!(starts_minute: 22 * 60 + 15, ends_minute: 22 * 60 + 30)
    create(:show_person_role_assignment, show: show, role: spot, assignable: ada)
    show.update!(own_call_times: true)
    CastCallTime.create!(show: show, person: ada, minute: 21 * 60 + 45)
    delete signout_path rescue nil
    post handle_signin_path, params: { email_address: ada.user.email_address, password: ada.user.password }

    get my_show_path(show)
    expect(response).to have_http_status(:ok)
    expect(page.at_css("[data-my-call]").text.squish).to eq("Your call time 9:45 PM")
    expect(page.at_css("[data-my-time]").text.squish).to include("about 10:15 to 10:30 PM")
  end

  it "reads a time after midnight as later that night, and only flags a conflict when the hours meet" do
    expect(SpotTimes.at(show, 60).to_date).to eq(night.to_date + 1)

    patch manage_update_casting_show_role_path(production, show, magic), params: { role: { starts_at: "22:15", ends_at: "22:30" } }, xhr: true
    create(:show_person_role_assignment, show: show, role: act("Magic"), assignable: ada)
    # The other show is on from 8:15 to 8:45, inside this one's hours
    busy = CastingConflicts.busy_map(show: guest, members: [ ada ])
    expect(busy["Person_#{ada.id}"].to_a.select(&:overlap?)).to be_empty

    act("Magic").update!(starts_minute: 20 * 60, ends_minute: 21 * 60)
    busy = CastingConflicts.busy_map(show: guest, members: [ ada ])
    expect(busy["Person_#{ada.id}"].to_a.select(&:overlap?)).not_to be_empty
  end
end
