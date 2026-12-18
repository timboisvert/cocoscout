# frozen_string_literal: true

require "rails_helper"

# Casting set-up (Tim, 2026-11-18). Each production is marked "We cast
# people in this production" or "We don't cast people in this production";
# a production people are cast in that has never been set up shows a "Not
# set up" panel that opens a step-by-step set-up; and the casting board, the
# production's page, and a date's page each say where casting stands.
RSpec.describe "Casting set-up", type: :request do
  let(:password) { "Password123!" }
  let(:owner) { create(:user, email_address: "owner@sg.example", password: password) }
  let(:org) { create(:organization, :pro, name: "The Holly Problem Co", owner: owner) }
  let(:production) { create(:production, organization: org, name: "The Holly Problem") }

  # Wizard state rides in Rails.cache; the test env cache is a null store.
  let(:memory_cache) { ActiveSupport::Cache::MemoryStore.new }

  before do
    allow(Rails).to receive(:cache).and_return(memory_cache)
    create(:organization_role, :manager, user: owner, organization: org)
    create(:person, user: owner).tap { |person| owner.update!(default_person: person) }
    post handle_signin_path, params: { email_address: owner.email_address, password: password }
    post set_organization_path(id: org.id)
  end

  def doc = Nokogiri::HTML(response.body)
  def text_of(node) = node.text.squish

  def board
    get manage_casting_production_path(production)
    expect(response).to have_http_status(:ok)
    doc
  end

  describe "the casting board's status" do
    it "shows the Not set up panel, with the way in, for a production that has never been set up" do
      panel = board.at_css("[data-casting-status='not_set_up']")

      expect(text_of(panel)).to include("Not set up", "Set up casting for The Holly Problem")
      link = panel.at_css("a[href='#{manage_casting_setup_path(production)}']")
      expect(text_of(link)).to eq("Set it up")
    end

    it "shows what casting is made of, each a way in, once it's set up" do
      create(:role, production: production, name: "Host")
      create(:role, production: production, name: "Performer", quantity: 4)
      create(:show, production: production, date_and_time: 1.week.from_now)
      create(:show, production: production, event_type: "rehearsal", date_and_time: 2.days.from_now)

      line = board.at_css("[data-casting-status='on']")
      # The section's action cards, on a phone and a computer: the ways in, Settings last
      cards = line.css("a").map { |tile| [ tile["href"], text_of(tile) ] }.uniq(&:first)
      expect(cards.map(&:first)).to eq([ manage_casting_order_path(production), manage_casting_talent_pool_path(production), manage_org_availability_path, manage_casting_settings_path(production) ])
      expect(text_of(line)).to include("Roles", "2 roles", "Talent Pool", "Nobody yet", "Settings", "Casting is enabled for 1 of the 2 dates coming up")
    end

    it "says Off, with the way to change it, when people aren't cast in the production" do
      production.update!(casts_people: false)

      line = board.at_css("[data-casting-status='off']")
      expect(text_of(line)).to include("Off", "We don't cast people in The Holly Problem.")
      expect(line.at_css("a[href='#{manage_casting_settings_path(production)}']")).to be_present
    end
  end

  describe "the casting board's list" do
    it "never says nothing is scheduled when dates exist with casting off" do
      create(:show, production: production, event_type: "rehearsal", date_and_time: 2.days.from_now)
      create(:show, production: production, event_type: "rehearsal", date_and_time: 3.days.from_now)

      note = board.at_css("[data-casting-list-note]")
      expect(response.body).not_to include("No upcoming shows scheduled.")
      expect(text_of(note)).to include("Casting is off for all 2 dates coming up, so there is nothing to cast here.")
      expect(note.at_css("a")["href"]).to eq(manage_casting_settings_section_path(production_id: production, section: "dates"))
    end

    it "says how many more dates have casting off under the ones it lists, and says so plainly when there are none at all" do
      expect(text_of(board.at_css("[data-casting-list-note]"))).to eq("No dates are coming up in The Holly Problem.")

      create(:show, production: production, date_and_time: 1.week.from_now)
      create(:show, production: production, event_type: "rehearsal", date_and_time: 2.days.from_now)
      expect(text_of(board.at_css("[data-casting-list-note]"))).to include("Casting is off for 1 more date coming up.")
    end
  end

  describe "set-up, step by step" do
    let(:venue) { create(:organization, :pro, name: "Stars & Garters") }
    let(:venue_production) { create(:production, organization: venue, production_type: "third_party", name: "The Holly Problem") }
    let!(:show) { create(:show, production: production, date_and_time: 2.weeks.from_now.change(hour: 20)) }
    let!(:rehearsal) { create(:show, production: production, event_type: "rehearsal", date_and_time: 1.week.from_now.change(hour: 18)) }
    let!(:booked) do
      theirs = create(:show, production: venue_production, date_and_time: 3.weeks.from_now.change(hour: 20))
      create(:show, production: production, linked_show: theirs, following_contract: true, date_and_time: theirs.date_and_time)
    end

    it "asks how you cast it on one page, saves the choice at once, and goes on to who you cast from" do
      # Set-up is the first state of Casting Settings' How you cast
      get manage_casting_setup_path(production)
      expect(response).to redirect_to(manage_casting_settings_path(production))
      follow_redirect!
      expect(response).to have_http_status(:ok)
      expect(doc.css("nav[aria-label='Settings sections'] a").map { |a| text_of(a) }).to eq([ "How you cast", "Who you cast from", "Roles", "Dates", "Attendance" ])
      expect(doc.css("input[name=way]").map { |radio| radio["value"] }).to eq(%w[lineup roles run none])
      expect(response.body).to include("How do you cast it?", "A new lineup for each date", "The same roles, with different people each date", "Continue to who you cast from")

      post manage_casting_setup_save_path(production), params: { way: "roles" }

      expect(response).to redirect_to(manage_casting_talent_pool_path(production))
      expect(production.reload).to have_attributes(casting_mode: "role_based", casting_source: "talent_pool", casting_setup_completed: true, casting_state: :on)
      # Shows are cast, rehearsals are not, and a date booked at a venue follows the rule too
      expect(show.reload.casting_enabled).to be(true)
      expect(rehearsal.reload.casting_enabled).to be(false)
    end

    it "builds the running order from a lineup you've used" do
      org.saved_lineups.create!(name: "Burlesque night", act_based: true, items: [
        { "name" => "Host", "kind" => "show_role", "quantity" => 1, "fill" => "anyone", "ids" => [] },
        { "name" => "Burlesque", "kind" => "act", "quantity" => 1, "fill" => "anyone", "ids" => [] },
        { "name" => "Intermission", "kind" => "break", "quantity" => 1, "fill" => "anyone", "ids" => [] } ])
      get manage_casting_settings_path(production)
      expect(response.body).to include("Start from a lineup you’ve used", "Burlesque night, 2 acts")

      post manage_casting_setup_save_path(production), params: { way: "lineup", lineup_id: org.saved_lineups.first.id }

      expect(production.reload).to have_attributes(casting_mode: "act_based", casting_state: :on)
      expect(production.roles.order(:position).pluck(:name)).to eq(%w[Host Burlesque Intermission])
    end

    it "stores that people aren't cast in it, and turns casting off on its coming dates" do
      show.update!(casting_enabled: true)
      post manage_casting_setup_save_path(production), params: { way: "none" }

      expect(response).to redirect_to(manage_production_path(production))
      expect(production.reload).to have_attributes(casts_people: false, casting_state: :off)
      expect(show.reload.casting_enabled).to be(false)
    end

    it "changes nothing without a choice" do
      post manage_casting_setup_save_path(production), params: { way: "whatever" }
      expect(response).to redirect_to(manage_casting_setup_path(production))
      expect(production.reload).to have_attributes(casting_setup_completed: false)
    end

    it "sends a production that's already set up, or one people aren't cast in, to Casting Settings" do
      create(:role, production: production)
      get manage_casting_setup_path(production)
      expect(response).to redirect_to(manage_casting_settings_path(production))
      expect(flash[:notice]).to include("already set up")

      production.update!(casts_people: false)
      get manage_casting_setup_path(production)
      expect(response).to redirect_to(manage_casting_settings_path(production))
      expect(flash[:notice]).to include("We don't cast people in The Holly Problem.")
    end

    it "is for the production's managers" do
      viewer = create(:user, password: password)
      create(:person, user: viewer).tap { |person| viewer.update!(default_person: person) }
      create(:organization_role, user: viewer, organization: org, company_role: "viewer")
      get signout_path
      post handle_signin_path, params: { email_address: viewer.email_address, password: password }
      post set_organization_path(id: org.id)

      get manage_casting_setup_path(production)
      expect(response).to redirect_to(manage_path)
    end
  end

  describe "Casting Settings" do
    let!(:show) { create(:show, production: production, date_and_time: 2.weeks.from_now) }
    let!(:rehearsal) { create(:show, production: production, event_type: "rehearsal", date_and_time: 1.week.from_now) }

    before { production.update!(casting_setup_completed: true) }

    it "opens with the production's answer, in Tim's words" do
      get manage_casting_settings_path(production)

      card = doc.at_css("[data-casting-answer]")
      expect(card["data-casting-answer"]).to eq("yes")
      expect(text_of(card)).to include("We cast people in this production", "We don't cast people in this production")
      expect(response.body).not_to include("Do you cast")
      expect(card.at_css("input[name=casts_people][value=yes]")["checked"]).to be_present
    end

    it "saves the answer and brings the coming dates into line with it" do
      patch manage_casting_answer_path(production), params: { casts_people: "no" }
      expect(response).to redirect_to(manage_casting_settings_path(production))
      expect(production.reload.casts_people).to be(false)
      expect(show.reload.casting_enabled).to be(false)

      patch manage_casting_answer_path(production), params: { casts_people: "yes" }
      expect(production.reload.casts_people).to be(true)
      expect(show.reload.casting_enabled).to be(true)
      expect(rehearsal.reload.casting_enabled).to be(false)
    end

    # Tim, 2026-11-18: the tabs read as a mess. Three tabs now (Casting,
    # Roles, Talent Pool), each a stack of cards like Ticketing's and Money's,
    # with the dates in a window opened from the first.
    it "has five sections, each a short stack of cards, and every one in the same frame" do
      cards = -> { doc.css("[data-settings-card]").map { |card| card["data-settings-card"] } }
      get manage_casting_settings_path(production)

      tabs = doc.css("nav[aria-label='Settings sections'] a").map { |a| text_of(a) }
      expect(tabs).to eq([ "How you cast", "Who you cast from", "Roles", "Dates", "Attendance" ])
      expect(response.body).not_to include("casts by roles", "casts by acts")
      expect(cards.call).to eq(%w[answer style cast-for call-times linked])

      get manage_casting_settings_section_path(production_id: production, section: "dates")
      expect(cards.call).to eq(%w[dates])
      get manage_casting_settings_section_path(production_id: production, section: "attendance")
      expect(cards.call).to eq(%w[attendance])

      # Who you cast from and the roles are sections of the same list
      [ manage_casting_talent_pool_path(production), manage_casting_order_path(production) ].each do |path|
        get path
        expect(response).to have_http_status(:ok)
        expect(doc.css("nav[aria-label='Settings sections'] a").map { |a| text_of(a) }).to eq(tabs)
      end
      get manage_casting_talent_pool_path(production)
      expect(cards.call).to include("source")
    end

    # The sections are a list down the side (Tim, 2026-11-20), so there is
    # no strip left to scroll in either direction.
    it "lists its sections down the side, with no strip to scroll" do
      get manage_casting_settings_path(production)

      list = doc.at_css("nav[aria-label='Settings sections']")
      expect(list["class"]).to include("hidden md:block")
      expect(list["class"]).not_to include("overflow-x-auto")
    end

    # Tim, 2026-11-18: "all events, just events of the following type, or
    # types... or only specific dates. Like ticketing got this right."
    it "asks which dates are cast the way Ticketing asks which it sells, and saving brings the coming dates into line" do
      get manage_casting_settings_section_path(production_id: production, section: "dates")

      card = doc.at_css("#dates[data-settings-card='dates']")
      expect(text_of(card.at_css("h2"))).to eq("Which dates?")
      expect(card.css("input[name=matching]").map { |radio| [ radio["value"], radio["checked"].present? ] })
        .to eq([ [ "all", true ], [ "event_types", false ], [ "manual", false ] ])
      expect(card.css("[data-casting-date]").map { |row| [ row["data-casting-date"].to_i, row.at_css("input")["checked"].present? ] })
        .to eq([ [ rehearsal.id, false ], [ show.id, true ] ])

      patch manage_casting_dates_path(production), params: { matching: "event_types", event_types: %w[rehearsal] }
      expect(response).to redirect_to(manage_casting_settings_section_path(production_id: production, section: "dates"))
      expect(production.reload).to have_attributes(casting_event_matching: "event_types", casting_event_type_filter: %w[rehearsal])
      expect(rehearsal.reload.casting_enabled).to be(true)
      expect(show.reload.casting_enabled).to be(false)

      patch manage_casting_dates_path(production), params: { matching: "manual", show_ids: [ show.id ] }
      expect(production.reload.casting_event_matching).to eq("manual")
      expect(show.reload.casting_enabled).to be(true)
      expect(rehearsal.reload.casting_enabled).to be(false)
      get manage_casting_settings_section_path(production_id: production, section: "dates")
      expect(doc.at_css("#dates input[name=matching][value=manual]")["checked"]).to be_present

      patch manage_casting_dates_path(production), params: { matching: "all" }
      expect(production.reload.casting_event_matching).to eq("all")
      expect(show.reload.casting_enabled).to be(true)
      expect(rehearsal.reload.casting_enabled).to be(false)
    end

    it "has nothing to choose under Which dates? when people aren't cast in the production" do
      production.update!(casts_people: false)

      get manage_casting_settings_section_path(production_id: production, section: "dates")
      card = doc.at_css("[data-settings-card='dates']")
      expect(card.at_css("input[name=matching]")).to be_nil
      expect(text_of(card.at_css("[data-casting-dates-off]"))).to include("We don't cast people in The Holly Problem, so none of its dates are cast.")

      patch manage_casting_dates_path(production), params: { matching: "manual", show_ids: [ show.id ] }
      expect(production.reload.casting_event_matching).to eq("all")
    end

    it "lands an old address on the section that holds it now" do
      get manage_casting_settings_section_path(production_id: production, section: "source")
      expect(response).to redirect_to(manage_casting_talent_pool_path(production))

      get manage_casting_settings_section_path(production_id: production, section: "general")
      expect(response).to redirect_to(manage_casting_settings_path(production))
    end

    it "saves who you cast and attendance from their own cards, and roles or acts from the Roles tab" do
      patch manage_update_casting_settings_path(production), params: { production: { casting_source: "manual" } }
      expect(response).to redirect_to(manage_casting_settings_path(production))
      expect(production.reload).to be_casting_manual

      patch manage_update_casting_settings_path(production), params: { production: { casting_source: "talent_pool" }, return_to: "cast_from" }
      expect(response).to redirect_to(manage_casting_talent_pool_path(production))

      # Attendance is a switch, not a tick box, and it sends "0" when off.
      get manage_casting_settings_section_path(production_id: production, section: "attendance")
      attendance = doc.at_css("[data-settings-card='attendance']")
      expect(attendance.at_css("input[type=checkbox][name='production[default_attendance_enabled]']")["class"]).to include("sr-only", "peer")
      expect(attendance.at_css("input[type=hidden][name='production[default_attendance_enabled]']")["value"]).to eq("0")
      expect(text_of(attendance)).to include("Take attendance at every new date", "When this is off, attendance is taken only at classes, workshops, and open mics.")

      patch manage_update_casting_settings_path(production), params: { production: { default_attendance_enabled: "1" } }
      expect(production.reload.default_attendance_enabled).to be(true)
      patch manage_update_casting_settings_path(production), params: { production: { default_attendance_enabled: "0" } }
      expect(production.reload.default_attendance_enabled).to be(false)

      get manage_casting_order_path(production)
      expect(doc.at_css("[data-action='click->role-editor#openAdd']").text.squish).to eq("Add a role")
      expect(response.body).not_to include("Next step")

      patch manage_update_casting_settings_path(production), params: { production: { casting_mode: "act_based" } }
      expect(response).to redirect_to(manage_casting_settings_path(production))
      expect(production.reload).to be_act_based
    end
  end

  describe "the production's own settings" do
    it "has a Casting tab with the same answer and the way into set-up" do
      get edit_manage_production_path(production)

      tab = doc.at_css("[data-production-casting-tab]")
      expect(tab.at_css("[data-casting-answer]")).to be_present
      expect(tab.at_css("input[name=return_to]")["value"]).to eq("production_edit")
      expect(tab.at_css("a[href='#{manage_casting_setup_path(production)}']")).to be_present
      expect(doc.css("nav button[data-tabs-target=tab]").map { |b| text_of(b) }).to include("Casting")

      patch manage_casting_answer_path(production), params: { casts_people: "no", return_to: "production_edit" }
      expect(response).to redirect_to(edit_manage_production_path(production, tab: 4))
    end

    it "has no Casting tab for a production booked by a contract" do
      contracted = create(:production, organization: org, production_type: "third_party")

      get edit_manage_production_path(contracted)
      expect(doc.at_css("[data-production-casting-tab]")).to be_nil
    end
  end

  describe "the production's page" do
    def cast_card
      get manage_production_path(production)
      expect(response).to have_http_status(:ok)
      doc.at_css("[data-production-cast]")
    end

    it "says Not set up, Casting enabled with counts, or Off on the Cast and talent pool card" do
      create(:show, production: production, date_and_time: 1.week.from_now)
      card = cast_card
      expect(card["data-casting-state"]).to eq("not_set_up")
      expect(text_of(card.at_css("[data-production-casting-badge]"))).to eq("Not set up")
      expect(card.at_css("a[href='#{manage_casting_setup_path(production)}']")).to be_present

      create(:role, production: production)
      card = cast_card
      expect(text_of(card.at_css("[data-production-casting-badge]"))).to eq("Casting enabled")
      expect(text_of(card.at_css("[data-production-pool]"))).to eq("Nobody in the talent pool · 1 role · Casting is enabled for the one date coming up")

      production.update!(casts_people: false)
      card = cast_card
      expect(text_of(card.at_css("[data-production-casting-badge]"))).to eq("Off")
      expect(text_of(card)).to include("We don't cast people in this production.")
    end

    context "with dates booked at another organization and casting not set up" do
      let(:venue) { create(:organization, :pro, name: "Stars & Garters") }
      let(:venue_production) { create(:production, organization: venue, production_type: "third_party") }

      before do
        2.times do |i|
          theirs = create(:show, production: venue_production, date_and_time: (2 + i).weeks.from_now)
          create(:show, production: production, linked_show: theirs, following_contract: true, date_and_time: theirs.date_and_time)
        end
      end

      it "says so once under To do, with both ways to answer it" do
        get manage_production_path(production)
        line = doc.at_css("[data-needs='casting']")
        # The box is headed "To do", never "Needs doing" (Tim, 2026-11-18).
        expect(text_of(doc.at_css("[data-production-needs-doing] h2"))).to eq("To do")
        expect(response.body).not_to include("Needs doing")

        expect(text_of(line)).to include("2 dates are booked at Stars & Garters, and casting isn't set up yet.")
        expect(line.at_css("a[href='#{manage_casting_setup_path(production)}']").text.squish).to eq("Set up casting")
        expect(text_of(line)).to include("We don't cast people in it")

        patch manage_casting_answer_path(production), params: { casts_people: "no", return_to: "production" }
        expect(response).to redirect_to(manage_production_path(production))
        expect(production.reload.casts_people).to be(false)
        expect(production.shows.pluck(:casting_enabled)).to all(be(false))

        follow_redirect!
        expect(doc.at_css("[data-needs='casting']")).to be_nil
      end

      it "goes once casting is set up" do
        create(:role, production: production)

        get manage_production_path(production)
        expect(doc.at_css("[data-needs='casting']")).to be_nil
      end
    end
  end

  describe "a date's page" do
    def date_page(show)
      get manage_show_path(production, show)
      expect(response).to have_http_status(:ok)
      doc
    end

    it "gives a casting-off date one quiet line with Turn casting on, which turns it on" do
      rehearsal = create(:show, production: production, event_type: "rehearsal", date_and_time: 1.week.from_now)
      create(:role, production: production)

      note = date_page(rehearsal).at_css("[data-show-casting-note='off']")
      expect(text_of(note)).to include("Casting is off for this rehearsal, so nobody is assigned to it.", "Turn casting on")

      post manage_turn_casting_on_show_path(production, rehearsal)
      expect(response).to redirect_to(manage_show_path(production, rehearsal))
      expect(rehearsal.reload.casting_enabled).to be(true)
      expect(date_page(rehearsal).at_css("[data-show-casting-note='off']")).to be_nil
    end

    it "says why when people aren't cast in the production" do
      production.update!(casts_people: false)
      show = create(:show, production: production, date_and_time: 1.week.from_now)

      note = date_page(show).at_css("[data-show-casting-note='off']")
      expect(text_of(note)).to include("We don't cast people in The Holly Problem, so casting is off for this show, and nobody is assigned to it.")
    end

    it "offers Set up casting, or Add roles, where it used to say No roles defined yet" do
      show = create(:show, production: production, date_and_time: 1.week.from_now)

      note = date_page(show).at_css("[data-show-casting-note='no_roles']")
      expect(response.body).not_to include("No roles defined yet")
      expect(text_of(note)).to include("Casting isn't set up for The Holly Problem yet, so there is nothing to cast on this date.")
      expect(note.at_css("a[href='#{manage_casting_setup_path(production)}']").text.squish).to eq("Set up casting")

      production.update!(casting_setup_completed: true)
      note = date_page(show).at_css("[data-show-casting-note='no_roles']")
      expect(text_of(note)).to include("The Holly Problem has no roles yet, so there is nothing to cast on this date.")
      add = note.at_css("a[href='#{manage_casting_order_path(production)}']")
      expect(add.text.squish).to eq("Add roles")
      # The date's own casting page is still a press away.
      expect(note.at_css("a[href='#{manage_casting_show_cast_path(production, show)}']").text.squish).to eq("Manage Cast")
    end

    it "draws the Casting card once there are roles" do
      create(:role, production: production, name: "Host")
      show = create(:show, production: production, date_and_time: 1.week.from_now)

      page = date_page(show)
      expect(page.at_css("[data-show-casting-note]")).to be_nil
      card = page.at_css("[data-show-casting]")
      expect(card["data-state"]).to eq("cast")
      expect(card.text.squish).to include("Casting", "Not cast", "Nobody is cast yet.", "Cast this date")
    end
  end

  describe "Home and the shows list" do
    let!(:role) { create(:role, production: production, name: "Host") }
    let!(:rehearsal) { create(:show, production: production, event_type: "rehearsal", date_and_time: 2.days.from_now.change(hour: 18)) }
    let!(:show) { create(:show, production: production, date_and_time: 2.days.from_now.change(hour: 20)) }

    it "never counts a casting-off date's roles as uncast" do
      week = HomeWeek.new(organization: org, user: owner, days: [ rehearsal.date_and_time.to_date ], shows: [ rehearsal, show ],
                          show_cast: {}, pro_manager: true)

      expect(week.row(rehearsal).cast).to be_nil
      expect(week.row(show).cast.uncast).to eq(1)
    end

    it "still shows who is on a casting-off date" do
      create(:show_person_role_assignment, show: rehearsal, role: role)
      week = HomeWeek.new(organization: org, user: owner, days: [ rehearsal.date_and_time.to_date ], shows: [ rehearsal ],
                          show_cast: {}, pro_manager: true)

      expect(week.row(rehearsal).cast).to have_attributes(uncast: 0, assigned: 1)
    end

    it "draws no role slots for a casting-off date on the production's shows list, as on the organization's" do
      get manage_production_shows_path(production, filter: "upcoming", view_mode: "all")
      expect(response).to have_http_status(:ok)
      empty_slots = doc.css("[data-tooltip-text*='(not assigned)']")
      expect(empty_slots.size).to eq(1)

      get manage_shows_path(filter: "upcoming", view_mode: "all")
      expect(doc.css("[data-tooltip-text*='(not assigned)']").size).to eq(1)
    end
  end

  # Tim, 2026-11-18: "I'd rather just the role, the number of them, that's
  # it." Crew is Staffing's now, so the Performing / Technical choice is gone
  # from every place a role is made, edited, or listed.
  describe "a role is its name and how many" do
    let!(:host) { create(:role, production: production, name: "Host", position: 1) }
    let!(:crew) { create(:role, production: production, name: "Board Op", position: 2) }
    let!(:show) { create(:show, production: production, date_and_time: 1.week.from_now) }

    it "offers no Performing / Technical choice in Casting Settings and labels no role with one" do
      get manage_casting_order_path(production)
      expect(response).to have_http_status(:ok)

      expect(doc.at_css("select[name='role[category]']")).to be_nil
      expect(doc.css("label").map { |label| text_of(label) }).not_to include("Category")
      visible = doc.css("span, h3, option").map { |node| text_of(node).downcase }
      expect(visible).not_to include("performing", "technical")
      expect(response.body).to include("Host", "Board Op")
    end

    it "lists a date's roles as one list, with no Performing or Technical headings, and no choice in the date's own roles" do
      get manage_casting_show_cast_path(production, show)
      expect(response).to have_http_status(:ok)

      expect(doc.css("h3").map { |heading| text_of(heading).downcase }).not_to include("performing", "technical")
      expect(doc.at_css("[data-show-roles-modal-target='categorySelect']")).to be_nil
      expect(doc.css("label").map { |label| text_of(label) }).not_to include("Category")
      expect(response.body).to include("Host", "Board Op")
    end

    it "makes every role a plain role, whatever a stale page posts" do
      post manage_create_casting_role_path(production), params: { role: { name: "Usher", quantity: "2", category: "technical" } }
      expect(production.roles.find_by!(name: "Usher")).to have_attributes(quantity: 2, category: "performing")

      patch manage_update_casting_role_path(production, crew), params: { role: { name: "Board Operator", quantity: "1", category: "technical" } }
      expect(crew.reload).to have_attributes(name: "Board Operator", category: "performing")
    end
  end

  describe "a new production" do
    it "is not set up for casting until someone chooses, and its dates follow the choice" do
      post manage_productions_wizard_create_path, params: { name: "Rental Night" }

      made = org.productions.find_by!(name: "Rental Night")
      expect(made).to have_attributes(casts_people: true, casting_state: :not_set_up, next_steps: true)

      post manage_casting_setup_save_path(made), params: { way: "none" }
      later = made.reload.shows.create!(event_type: "show", date_and_time: 5.weeks.from_now, is_online: true)
      expect(later.casting_enabled).to be(false)
    end
  end

  describe "the add-a-date wizard" do
    it "starts a show with casting off in a production people aren't cast in, and the tick box still wins" do
      production.update!(casts_people: false)

      post manage_shows_wizard_save_event_type_path(production), params: { event_type: "show" }
      get manage_shows_wizard_details_path(production)
      expect(doc.at_css("input[type=checkbox][name=casting_enabled]")["checked"]).to be_nil
      expect(response.body).to include("It starts off because we don't cast people in The Holly Problem.")

      post manage_shows_wizard_save_details_path(production), params: { casting_enabled: "1" }
      expect(memory_cache.read("show_wizard:#{owner.id}:#{production.id}").with_indifferent_access[:casting_enabled]).to be(true)
    end
  end
end
