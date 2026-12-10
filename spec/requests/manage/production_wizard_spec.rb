# frozen_string_literal: true

require "rails_helper"

RSpec.describe "Production wizard", type: :request do
  let(:password) { "Password123!" }
  let(:user) { create(:user, password: password) }
  let!(:person) { create(:person, user: user).tap { |p| user.update!(default_person: p) } }

  # Wizard state rides in Rails.cache; the test env cache is a null store.
  let(:memory_cache) { ActiveSupport::Cache::MemoryStore.new }
  before { allow(Rails).to receive(:cache).and_return(memory_cache) }

  def set_up_org(pro: false)
    org = pro ? create(:organization, :pro, owner: user) : create(:organization, owner: user)
    OrganizationRole.create!(user: user, organization: org, company_role: "manager")
    org.people << person
    post handle_signin_path, params: { email_address: user.email_address, password: password }
    get manage_path # auto-selects the single org
    org
  end

  describe "free production limit" do
    it "stops a Producer-plan org at the wizard door with the upgrade pitch" do
      org = set_up_org
      create(:production, organization: org)

      get manage_productions_wizard_path

      expect(response).to redirect_to(section_manage_organization_path(org, section: "billing"))
      expect(flash[:notice]).to include("Upgrade to Pro")
    end

    it "lets a Pro org through" do
      set_up_org(pro: true)
      create(:production, organization: Current.organization || Organization.last)

      get manage_productions_wizard_path
      expect(response).to have_http_status(:ok)
    end
  end

  describe "genre" do
    it "never prefills the roles step from the genre" do
      set_up_org(pro: true)

      post manage_productions_wizard_save_name_path, params: { name: "Fourth Wall", genre: "improv" }
      get manage_productions_wizard_roles_path

      expect(response.body).not_to include('value="Player"')
      expect(response.body).not_to include('value="Coach"')
    end

    it "stamps the genre on the created production and lands on the manage home" do
      set_up_org(pro: true)

      post manage_productions_wizard_save_name_path, params: { name: "Fourth Wall", genre: "improv" }
      post manage_productions_wizard_save_casting_path, params: { casting_source: "talent_pool" }
      post manage_productions_wizard_save_roles_path, params: { has_roles: "no" }
      post manage_productions_wizard_save_schedule_path, params: { schedule_type: "later" }
      post manage_productions_wizard_create_path

      expect(Production.find_by(name: "Fourth Wall").genre).to eq("improv")
      expect(response).to redirect_to(manage_path)
      expect(user.reload.guide_active?(:production_next_steps)).to be(true)
    end

    it "ignores a genre outside the catalog" do
      set_up_org(pro: true)

      post manage_productions_wizard_save_name_path, params: { name: "Mystery", genre: "polka" }
      post manage_productions_wizard_save_casting_path, params: { casting_source: "talent_pool" }
      post manage_productions_wizard_save_roles_path, params: { has_roles: "no" }
      post manage_productions_wizard_save_schedule_path, params: { schedule_type: "later" }
      post manage_productions_wizard_create_path

      expect(Production.find_by(name: "Mystery").genre).to be_nil
    end
  end

  # Shows & Events → New show → "Create a new production": make it, then go
  # straight on to the show — no Shows step of its own in between.
  describe "starting from the show wizard" do
    it "skips its own Shows step and lands in the new production's show wizard" do
      set_up_org(pro: true)

      get manage_productions_wizard_path(next: "show_wizard")
      post manage_productions_wizard_save_name_path, params: { name: "Late Night" }
      post manage_productions_wizard_save_casting_path, params: { casting_source: "none" }

      get manage_productions_wizard_schedule_path
      expect(response).to redirect_to(manage_productions_wizard_tickets_path)

      get manage_productions_wizard_tickets_path
      expect(response.body).to include(manage_productions_wizard_casting_path) # Back skips Shows
      get manage_productions_wizard_review_path
      expect(response.body).not_to include(">Shows<")
      expect(response.body).to include(manage_productions_wizard_tickets_path) # Back is Tickets
      expect(response.body).to include("set up its first show or event")

      post manage_productions_wizard_create_path
      production = Production.find_by(name: "Late Night")
      expect(response).to redirect_to(manage_shows_wizard_path(production))
      expect(production.shows).to be_empty
    end

    it "doesn't carry the detour into a later, ordinary start" do
      set_up_org(pro: true)

      get manage_productions_wizard_path(next: "show_wizard")
      get manage_productions_wizard_path, headers: { "HTTP_REFERER" => "http://www.example.com/manage/productions" }
      post manage_productions_wizard_save_name_path, params: { name: "Plain" }
      post manage_productions_wizard_save_casting_path, params: { casting_source: "none" }

      get manage_productions_wizard_schedule_path
      expect(response).to have_http_status(:ok)
    end
  end

  describe "casting style" do
    def walk_to_casting_style(name: "Velvet Hour")
      post manage_productions_wizard_save_name_path, params: { name: name }
      post manage_productions_wizard_save_casting_path, params: { casting_source: "talent_pool" }
    end

    it "follows the casting source with the casting style step" do
      set_up_org(pro: true)
      walk_to_casting_style

      expect(response).to redirect_to(manage_productions_wizard_casting_style_path)
      get manage_productions_wizard_casting_style_path
      expect(response).to have_http_status(:ok)
      expect(response.body).to include("Build a running order")
    end

    it "skips style, roles and pay entirely when there is no casting" do
      set_up_org(pro: true)
      post manage_productions_wizard_save_name_path, params: { name: "Rental" }
      post manage_productions_wizard_save_casting_path, params: { casting_source: "none" }

      expect(response).to redirect_to(manage_productions_wizard_schedule_path)
    end

    it "saves act_based and stamps it on the production" do
      set_up_org(pro: true)
      walk_to_casting_style
      post manage_productions_wizard_save_casting_style_path, params: { casting_mode: "act_based" }
      expect(response).to redirect_to(manage_productions_wizard_roles_path)

      get manage_productions_wizard_roles_path
      expect(response.body).to include("Build your lineup")
      expect(response.body).to include("Add intermission")
      expect(response.body).to include('<option value="break" >Intermission</option>')

      post manage_productions_wizard_save_roles_path, params: { has_roles: "no" }
      post manage_productions_wizard_save_pay_path, params: { pays_performers: "no" }
      post manage_productions_wizard_save_schedule_path, params: { schedule_type: "later" }
      post manage_productions_wizard_create_path

      expect(Production.find_by(name: "Velvet Hour")).to be_act_based
    end

    it "falls back to role_based for an unknown mode" do
      set_up_org(pro: true)
      walk_to_casting_style
      post manage_productions_wizard_save_casting_style_path, params: { casting_mode: "sideways" }
      post manage_productions_wizard_save_roles_path, params: { has_roles: "no" }
      post manage_productions_wizard_save_pay_path, params: { pays_performers: "no" }
      post manage_productions_wizard_save_schedule_path, params: { schedule_type: "later" }
      post manage_productions_wizard_create_path

      expect(Production.find_by(name: "Velvet Hour")).to be_role_based
    end

    it "parses a break row in act mode and creates it as a break in lineup order" do
      set_up_org(pro: true)
      walk_to_casting_style
      post manage_productions_wizard_save_casting_style_path, params: { casting_mode: "act_based" }
      post manage_productions_wizard_save_roles_path, params: {
        has_roles: "yes",
        roles: {
          "0" => { name: "Magic", quantity: "4", category: "performing" },
          "1" => { name: "Intermission", category: "break" },
          "2" => { name: "Aerial", category: "performing" }
        }
      }

      get manage_productions_wizard_review_path
      expect(response.body).to include("Lineup")
      expect(response.body).to include("Acts")

      post manage_productions_wizard_save_pay_path, params: { pays_performers: "no" }
      post manage_productions_wizard_save_schedule_path, params: { schedule_type: "later" }
      post manage_productions_wizard_create_path

      production = Production.find_by(name: "Velvet Hour")
      roles = production.roles.order(:position)
      expect(roles.map(&:name)).to eq(%w[Magic Intermission Aerial])
      expect(roles.map(&:category)).to eq(%w[performing break performing])
      # An act is one thing in the running order, whatever quantity was posted.
      expect(roles.map(&:quantity)).to eq([ 1, 1, 1 ])
    end

    it "refuses a break row in role mode" do
      set_up_org(pro: true)
      walk_to_casting_style
      post manage_productions_wizard_save_casting_style_path, params: { casting_mode: "role_based" }
      post manage_productions_wizard_save_roles_path, params: {
        has_roles: "yes",
        roles: { "0" => { name: "Pause", quantity: "2", category: "break" } }
      }
      post manage_productions_wizard_save_pay_path, params: { pays_performers: "no" }
      post manage_productions_wizard_save_schedule_path, params: { schedule_type: "later" }
      post manage_productions_wizard_create_path

      role = Production.find_by(name: "Velvet Hour").roles.first
      expect(role.category).to eq("performing")
      expect(role.quantity).to eq(2)
    end
  end

  describe "pay step" do
    def walk_to_pay(name: "Velvet Hour")
      post manage_productions_wizard_save_name_path, params: { name: name }
      post manage_productions_wizard_save_casting_path, params: { casting_source: "talent_pool" }
      post manage_productions_wizard_save_casting_style_path, params: { casting_mode: "role_based" }
      post manage_productions_wizard_save_roles_path, params: { has_roles: "no" }
    end

    it "is skipped for an org without the Money feature" do
      set_up_org(pro: false)
      walk_to_pay

      expect(response).to redirect_to(manage_productions_wizard_schedule_path)
      get manage_productions_wizard_pay_path
      expect(response).to redirect_to(manage_productions_wizard_schedule_path)
    end

    it "is shown for a Pro org" do
      set_up_org(pro: true)
      walk_to_pay

      expect(response).to redirect_to(manage_productions_wizard_pay_path)
      get manage_productions_wizard_pay_path
      expect(response).to have_http_status(:ok)
      expect(response.body).to include("Will performers be paid for this production?")
    end

    it "offers only 'set up a new one' and 'decide later' when the org has no calculations" do
      set_up_org(pro: true)
      walk_to_pay
      get manage_productions_wizard_pay_path

      expect(response.body).not_to include('data-card-value="existing"')
      expect(response.body).to include('data-card-value="new"')
      expect(response.body).to include('data-card-value="later"')
      expect(response.body).to include("You'll build it in a short wizard right after the production is created")
      expect(response.body).not_to include("new_scheme_preset")
      expect(response.body).not_to include("Recommended")
      expect(response.body).not_to include("payout scheme")
    end

    it "lists the org's calculations as radio cards, not a select" do
      org = set_up_org(pro: true)
      create(:payout_scheme, organization: org, production: nil, name: "Door split")
      walk_to_pay
      get manage_productions_wizard_pay_path

      expect(response.body).to include('data-card-value="existing"')
      expect(response.body).to include("Use an existing calculation")
      expect(response.body).to include("Door split")
      expect(response.body).to match(/<input type="radio" name="payout_scheme_id" value="\d+"/)
      expect(response.body).not_to include("<select")
    end

    it "sends them into the calculation wizard for the new production when they choose to set up a new one" do
      set_up_org(pro: true)
      walk_to_pay

      post manage_productions_wizard_save_pay_path, params: { pays_performers: "yes", pay_choice: "new" }
      expect(response).to redirect_to(manage_productions_wizard_schedule_path)

      get manage_productions_wizard_review_path
      expect(response.body).to include("New calculation — set up right after creating")

      post manage_productions_wizard_save_schedule_path, params: { schedule_type: "later" }
      post manage_productions_wizard_create_path

      production = Production.find_by(name: "Velvet Hour")
      expect(production).to be_present
      expect(response).to redirect_to(manage_money_payout_calculation_wizard_start_path(
        production_id: production.id, return_to: edit_manage_production_path(production, tab: 6)
      ))
      expect(flash[:notice]).to include("now set up how its performers are paid")
      expect(PayoutScheme.where(organization: production.organization)).to be_empty
      expect(PayoutSchemeDefault.where(production_id: production.id)).to be_empty
    end

    it "makes the chosen calculation the new production's default" do
      org = set_up_org(pro: true)
      scheme = create(:payout_scheme, organization: org, production: nil, name: "Door split")
      other_org_scheme = create(:payout_scheme, name: "Not ours")
      walk_to_pay
      get manage_productions_wizard_pay_path
      expect(response.body).to include("Door split")
      expect(response.body).not_to include("Not ours")

      post manage_productions_wizard_save_pay_path, params: { pays_performers: "yes", pay_choice: "existing", payout_scheme_id: scheme.id }
      expect(response).to redirect_to(manage_productions_wizard_schedule_path)

      get manage_productions_wizard_review_path
      expect(response.body).to include("Existing calculation: Door split")

      post manage_productions_wizard_save_schedule_path, params: { schedule_type: "later" }
      post manage_productions_wizard_create_path

      production = Production.find_by(name: "Velvet Hour")
      expect(response).to redirect_to(manage_path)
      default = PayoutSchemeDefault.find_by(production_id: production.id)
      expect(default.payout_scheme).to eq(scheme)
      expect(default.effective_from).to eq(Date.current)
      expect(other_org_scheme.payout_scheme_defaults).to be_empty
    end

    it "ignores a calculation from another organization" do
      set_up_org(pro: true)
      other_org_scheme = create(:payout_scheme, name: "Not ours")
      walk_to_pay

      post manage_productions_wizard_save_pay_path, params: { pays_performers: "yes", pay_choice: "existing", payout_scheme_id: other_org_scheme.id }
      expect(response).to have_http_status(:unprocessable_content)
      expect(response.body).to include("or set up a new one")

      post manage_productions_wizard_save_schedule_path, params: { schedule_type: "later" }
      post manage_productions_wizard_create_path

      production = Production.find_by(name: "Velvet Hour")
      expect(PayoutSchemeDefault.where(production_id: production.id)).to be_empty
    end

    it "lets them say yes and decide later" do
      set_up_org(pro: true)
      walk_to_pay
      post manage_productions_wizard_save_pay_path, params: { pays_performers: "yes", pay_choice: "later" }
      expect(response).to redirect_to(manage_productions_wizard_schedule_path)

      get manage_productions_wizard_review_path
      expect(response.body).to include("Decide later")

      post manage_productions_wizard_save_schedule_path, params: { schedule_type: "later" }
      post manage_productions_wizard_create_path

      production = Production.find_by(name: "Velvet Hour")
      expect(production).to be_present
      expect(response).to redirect_to(manage_path)
      expect(PayoutSchemeDefault.where(production_id: production.id)).to be_empty
    end

    it "shows 'Not paid' on review when performers aren't paid" do
      set_up_org(pro: true)
      walk_to_pay
      post manage_productions_wizard_save_pay_path, params: { pays_performers: "no" }
      get manage_productions_wizard_review_path

      expect(response.body).to include("Not paid")

      post manage_productions_wizard_save_schedule_path, params: { schedule_type: "later" }
      post manage_productions_wizard_create_path
      expect(Production.find_by(name: "Velvet Hour").pays_performers).to be(false)
    end
  end

  # The schedule step collects the show wizard's field set — type, duration,
  # call time, location + space (or online), subtitle — not just a date.
  describe "schedule step" do
    let(:org) { set_up_org(pro: true) }
    let!(:location) { create(:location, organization: org, name: "The Velvet Room") }
    let!(:space) { location.location_spaces.create!(name: "Back Bar") }

    def walk_to_schedule
      post manage_productions_wizard_save_name_path, params: { name: "Velvet Hour" }
      post manage_productions_wizard_save_casting_path, params: { casting_source: "talent_pool" }
      post manage_productions_wizard_save_casting_style_path, params: { casting_mode: "role_based" }
      post manage_productions_wizard_save_roles_path, params: { has_roles: "no" }
    end

    it "offers duration, call time, space and online fields on the step" do
      walk_to_schedule
      get manage_productions_wizard_schedule_path

      expect(response.body).to include('name="details[duration_minutes]"')
      expect(response.body).to include('name="details[call_time_enabled]"')
      expect(response.body).to include('name="details[location_space_id]"')
      expect(response.body).to include('name="details[online_location_info]"')
      expect(response.body).to include('name="details[secondary_name]"')
      expect(response.body).to include("Back Bar")
    end

    it "creates a single show carrying every detail" do
      walk_to_schedule
      post manage_productions_wizard_save_schedule_path, params: {
        schedule_type: "single",
        shows: { "0" => { date_and_time: "2026-10-03T20:00" } },
        details: { event_type: "show", duration_minutes: "90", call_time_enabled: "1", call_time_offset_minutes: "45",
                   is_online: "false", location_id: location.id, location_space_id: space.id, secondary_name: "Opening Night" }
      }

      get manage_productions_wizard_review_path
      expect(response.body).to include("The Velvet Room · Back Bar")
      expect(response.body).to include("1 hr 30 min")

      post manage_productions_wizard_create_path
      show = Production.find_by(name: "Velvet Hour").shows.sole
      expect(show).to have_attributes(event_type: "show", duration_minutes: 90, location_id: location.id,
                                      location_space_id: space.id, is_online: false, secondary_name: "Opening Night",
                                      call_time_enabled: true, recurrence_group_id: nil)
      expect(show.call_time).to eq(show.date_and_time - 45.minutes)
    end

    it "drops the venue when the show is online" do
      walk_to_schedule
      post manage_productions_wizard_save_schedule_path, params: {
        schedule_type: "single",
        shows: { "0" => { date_and_time: "2026-10-03T20:00" } },
        details: { event_type: "rehearsal", is_online: "true", location_id: location.id, location_space_id: space.id,
                   online_location_info: "Zoom link to follow" }
      }
      post manage_productions_wizard_create_path

      show = Production.find_by(name: "Velvet Hour").shows.sole
      expect(show).to have_attributes(event_type: "rehearsal", is_online: true, location_id: nil, location_space_id: nil,
                                      online_location_info: "Zoom link to follow", call_time_enabled: false, call_time: nil)
    end

    it "gives a repeating series the shared details and one recurrence group" do
      walk_to_schedule
      post manage_productions_wizard_save_schedule_path, params: {
        schedule_type: "repeating",
        recurring: { frequency: "weekly", day_of_week: "5", time: "21:00", start_date: "2026-10-01", end_date: "2026-10-17" },
        details: { event_type: "show", duration_minutes: "120", is_online: "false", location_id: location.id, location_space_id: space.id }
      }
      post manage_productions_wizard_create_path

      shows = Production.find_by(name: "Velvet Hour").shows.order(:date_and_time)
      expect(shows.size).to eq(3)
      expect(shows.map(&:location_space_id).uniq).to eq([ space.id ])
      expect(shows.map(&:duration_minutes).uniq).to eq([ 120 ])
      expect(shows.map(&:recurrence_group_id).uniq.size).to eq(1)
      expect(shows.first.recurrence_group_id).to be_present
      expect(shows.map(&:recurrence_pattern).uniq).to eq([ "weekly" ])
    end
  end

  # Tim, 2026-12-10: the poster is not collected here any more, and "Do you
  # know when your first shows are?" is part of the one Shows step.
  describe "the steps that were dropped" do
    it "goes from the name straight to casting, with no Poster step and one Shows step" do
      set_up_org
      post manage_productions_wizard_save_name_path, params: { name: "Fourth Wall" }
      expect(response).to redirect_to(manage_productions_wizard_casting_path)
      follow_redirect!
      steps = Nokogiri::HTML(response.body).text
      expect(steps).not_to include("Poster")
      expect { get "/manage/productions/wizard/poster" }.to raise_error(ActionController::RoutingError).or change { response.status }.to(404)

      post manage_productions_wizard_save_casting_path, params: { casting_source: "none" }
      expect(response).to redirect_to(manage_productions_wizard_schedule_path)
      follow_redirect!
      expect(response.body).to include("When are your first shows?", "Single event", "Repeating event", "I'll add shows later")

      post manage_productions_wizard_save_schedule_path, params: { schedule_type: "later" }
      expect(response).to redirect_to(manage_productions_wizard_tickets_path)
      get manage_productions_wizard_schedule_path
      expect(Nokogiri::HTML(response.body).at_css("input[name='schedule_type'][value='later']")["checked"]).to be_present
      get manage_productions_wizard_review_path
      expect(response.body).to include("No shows scheduled yet")
      expect(response.body).not_to include("No poster added")
      post manage_productions_wizard_create_path
      production = Production.find_by!(name: "Fourth Wall")
      expect(production.shows).to be_empty
      expect(production.posters).to be_empty
    end
  end

  # Round 9 §3 (2026-10-06): the Tickets question is a step of its own.
  describe "the Tickets step" do
    def walk_to_tickets(name)
      post manage_productions_wizard_save_name_path, params: { name: name }
      post manage_productions_wizard_save_casting_path, params: { casting_source: "none" }
      post manage_productions_wizard_save_schedule_path, params: { schedule_type: "single", details: { event_type: "show", is_online: "true", online_location_info: "Zoom" },
                                                                   shows: { "0" => { date_and_time: 10.days.from_now.change(hour: 19).iso8601 } } }
      expect(response).to redirect_to(manage_productions_wizard_tickets_path)
    end

    it "sells on CocoScout from the wizard: the setup, every date on sale right away, the box office open" do
      org = set_up_org(pro: true)
      walk_to_tickets("Twilight")
      get manage_productions_wizard_tickets_path
      expect(response.body).to include("Where do people get tickets for Twilight?", "Sell them on CocoScout", "Somewhere else", "No tickets")

      post manage_productions_wizard_save_tickets_path, params: { tickets: { mode: "cocoscout", fee_mode: "buyer", schedule_mode: "immediate",
                                                                            tiers: { "0" => { name: "General", price: "20", seats: "60" } } } }
      expect(response).to redirect_to(manage_productions_wizard_review_path)
      get manage_productions_wizard_review_path
      expect(response.body).to include("Sold on CocoScout: General $20", "Every date goes on sale right away")

      post manage_productions_wizard_create_path
      production = Production.find_by!(name: "Twilight")
      expect(production.tickets_mode).to eq("cocoscout")
      expect(production.production_ticketing).to have_attributes(enabled: true, schedule_mode: "immediate")
      expect(production.shows.sole.ticket_listing).to have_attributes(status: "on_sale", on_sale_at: nil)
      expect(TicketingProfile.for(org).enabled?).to be(true)
    end

    it "starts from a ticket set: only the sets for the room the dates are in, and the set's types made as they are" do
      org = set_up_org(pro: true)
      location = create(:location, organization: org, name: "The Lodge")
      room = location.location_spaces.create!(name: "Main Stage", capacity: 60)
      other = location.location_spaces.create!(name: "The Cellar", capacity: 30)
      set = org.ticket_sets.create!(name: "A: General and VIP", location_space: room)
      general = set.types.create!(name: "General", price_cents: 2500, quantity: 44, position: 0)
      set.types.create!(name: "4-pack", price_cents: 8000, admits: 4, bundle_of: general, position: 1)
      org.ticket_sets.create!(name: "Cellar prices", location_space: other).types.create!(name: "General", price_cents: 1500)
      org.ticket_sets.create!(name: "Any room set").types.create!(name: "Standing", price_cents: 1000)
      org.ticket_sets.create!(name: "No prices yet").types.create!(name: "Student", quantity: 20)

      post manage_productions_wizard_save_name_path, params: { name: "Velvet Hour" }
      post manage_productions_wizard_save_casting_path, params: { casting_source: "none" }
      post manage_productions_wizard_save_schedule_path, params: { schedule_type: "single", shows: { "0" => { date_and_time: 10.days.from_now.change(hour: 19).iso8601 } },
                                                                   details: { event_type: "show", is_online: "false", location_id: location.id, location_space_id: room.id } }
      get manage_productions_wizard_tickets_path
      buttons = Nokogiri::HTML(response.body).css("[data-ticket-sets] button")
      expect(buttons.map { |b| b.text.squish }).to eq([ "A: General and VIP", "Any room set" ])
      expect(buttons.first["data-summary"]).to eq("General $25.00 and 4-pack $80.00")

      post manage_productions_wizard_save_tickets_path, params: { tickets: { mode: "cocoscout", fee_mode: "buyer", schedule_mode: "immediate", ticket_set_id: set.id,
                                                                            tiers: { "0" => { name: "General", price: "", seats: "" } } } }
      get manage_productions_wizard_tickets_path
      expect(Nokogiri::HTML(response.body).at_css("[data-tickets-question-target='setSummary']").text.squish).to include("Starting from A: General and VIP: General $25.00 and 4-pack $80.00.")
      get manage_productions_wizard_review_path
      expect(response.body).to include("starting from A: General and VIP")

      post manage_productions_wizard_create_path
      setup = Production.find_by!(name: "Velvet Hour").production_ticketing
      expect(setup).to have_attributes(enabled: true, ticket_set_id: set.id)
      tiers = setup.ticket_tiers.order(:position)
      expect(tiers.map { |t| [ t.name, t.price_cents, t.quantity, t.admits ] }).to eq([ [ "General", 2500, 44, 1 ], [ "4-pack", 8000, nil, 4 ] ])
      expect(tiers.last.bundle_of).to eq(tiers.first)
      expect(setup.production.shows.sole.ticket_listing.status).to eq("on_sale")
    end

    it "offers only a link or no tickets on a free plan, and keeps the answer" do
      set_up_org(pro: false)
      walk_to_tickets("Open Mic")
      get manage_productions_wizard_tickets_path
      expect(response.body).to include("Part of Pro")
      expect(response.body).to match(/value="cocoscout"[^>]*disabled="disabled"/)

      post manage_productions_wizard_save_tickets_path, params: { tickets: { mode: "elsewhere", url: "eventbrite.com/e/open-mic" } }
      get manage_productions_wizard_review_path
      expect(response.body).to include("On Eventbrite")
      post manage_productions_wizard_create_path
      production = Production.find_by!(name: "Open Mic")
      expect(production.attributes.values_at("tickets_mode", "tickets_url")).to eq([ "elsewhere", "https://eventbrite.com/e/open-mic" ])
      expect(production.organization.ticket_sources.pluck(:name)).to include("Eventbrite")
      expect(TicketLink.for(production.shows.sole).site).to eq("Eventbrite")
    end
  end
end
