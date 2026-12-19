# frozen_string_literal: true

require "rails_helper"

# Casting's front page: the coming dates in one list, soonest first; and the offer to
# schedule a role that is really a shift in Staffing.
RSpec.describe "Casting's front page", type: :request do
  let(:password) { "Password123!" }
  let(:owner) { create(:user, password: password) }
  let!(:org) { create(:organization, :pro, owner: owner) }
  let!(:owner_role) { create(:organization_role, :manager, user: owner, organization: org) }
  let!(:production) { create(:production, organization: org, name: "Bright Star Circus", casting_setup_completed: true) }
  let!(:host) { create(:role, production: production, name: "Host", position: 1, quantity: 1) }
  let!(:ada) { create(:person, name: "Ada Actor").tap { |one| org.people << one } }
  let!(:bo) { create(:person, name: "Bo Player").tap { |one| org.people << one } }

  before { post handle_signin_path, params: { email_address: owner.email_address, password: password } }

  def doc = Nokogiri::HTML(response.body)
  def date(weeks) = create(:show, production: production, casting_enabled: true, date_and_time: weeks.weeks.from_now.change(hour: 12))
  def states = doc.css("[data-front-row]").to_h { |row| [ row["data-front-row"].to_i, row["data-state"] ] }

  describe "the lists" do
    it "lists the coming dates in one list, soonest first, each saying what it still wants" do
      open_date = date(1)
      cast_only = date(2).tap { |show| show.show_person_role_assignments.create!(role: host, assignable: ada) }
      done = date(3).tap { |show| show.show_person_role_assignments.create!(role: host, assignable: ada); show.finalize_casting! }
      dropped = date(4).tap do |show|
        show.show_person_role_assignments.create!(role: host, assignable: bo)
        show.finalize_casting!
        RoleVacancy.create!(show: show, role: host, vacated_by: ada, status: "open")
      end
      date(-1)
      create(:show, production: production, casting_enabled: false, date_and_time: 5.weeks.from_now)

      get manage_casting_path
      expect(response).to have_http_status(:ok)
      expect(states).to eq(open_date.id => "cast", cast_only.id => "notify", done.id => "done", dropped.id => "replace")

      # Tim, 2026-12-18: one list in date order, never To do and then the rest.
      expect(doc.css("[data-casting-list]").size).to eq(1)
      to_do = doc.at_css("[data-casting-list='dates']")
      expect(to_do.css("[data-front-row]").map { |row| row["data-front-row"].to_i }).to eq([ open_date.id, cast_only.id, done.id, dropped.id ])
      expect(to_do.at_css("h2")).to be_nil
      expect(doc.text).not_to include("To do", "Cast and notified", "Nothing to do")
      expect(to_do.text.squish).to include("Not cast", "Not notified", "Notify the cast", "Find a replacement")
      expect(to_do.at_css("[data-front-row='#{dropped.id}'] [data-front-out]")["data-tooltip-text"]).to eq("Ada Actor can’t make it - Host")
      # A date to notify or replace carries a dot on its menu; one to cast does not
      expect(doc.css("[data-front-row]").select { |row| row.at_css("[data-menu-alert]") }.map { |row| row["data-front-row"].to_i }).to eq([ cast_only.id, dropped.id ])
      expect(to_do.css("[data-front-row='#{cast_only.id}'] [data-menu-alert-item]").map { |dot| dot.parent.text.squish }.uniq).to eq([ "Notify the cast" ])
      expect(to_do.at_css("[data-front-row='#{cast_only.id}'] [data-front-face]")["data-tooltip-text"]).to eq("Ada Actor - Host")
      expect(to_do.at_css("[data-front-row='#{dropped.id}'] a[href='#{manage_casting_vacancy_path(production, RoleVacancy.last)}']")).to be_present
      expect(doc.text).to include("Talent Pools", "Availability", "Casting Tables", "Lineups")
    end

    # Tim, 2026-12-19: Casting said "124 pools, 179 people", counting every
    # production's own pool, empty or not, and deleted ones.
    it "counts the talent pools that Talent pools lists" do
      other = create(:production, organization: org, name: "Empty Revue")
      company = create(:talent_pool, :for_any, organization: org, name: "Saturday company")
      create(:talent_pool_membership, talent_pool: company, member: ada)
      create(:talent_pool_membership, talent_pool: production.talent_pool, member: bo)
      expect(other.talent_pool).to be_present # its own, with nobody in it

      get manage_casting_path
      expect(Nokogiri::HTML(response.body).text.squish).to include("2 pools, 2 people")
    end

    it "shows everyone cast, in the order of the roles" do
      first = create(:role, production: production, name: "Opener", position: 0, quantity: 1)
      show = date(1)
      show.show_person_role_assignments.create!(role: host, assignable: ada)
      show.show_person_role_assignments.create!(role: first, assignable: bo)
      get manage_casting_path
      expect(doc.css("[data-front-row='#{show.id}'] [data-front-face]").map { |face| face["data-tooltip-text"] }).to eq([ "Bo Player - Opener", "Ada Actor - Host" ])
    end

    it "says what a production's casting wants at the top of its page, and nothing when it wants nothing" do
      quiet = date(1)
      get manage_casting_production_path(production)
      expect(doc.at_css("[data-casting-actions]")).to be_nil
      expect(doc.at_css("[data-casting-list='dates'] h2")).to be_nil
      expect(states).to eq(quiet.id => "cast")

      waiting = date(2).tap { |show| show.show_person_role_assignments.create!(role: host, assignable: ada) }
      get manage_casting_production_path(production)
      box = doc.at_css("[data-casting-actions]")
      # The shared Actions box: one line a date, and the line opens it
      expect(box.at_css("h2").text.squish).to eq("Actions")
      expect(box.text.squish).to include("Notify", "1 person cast and not notified", waiting.date_and_time.strftime("%A, %B %-d"))
      expect(box.at_css("a[href='#{manage_casting_show_cast_path(production, waiting)}']")).to be_present

      # Casting's own front page has it too, naming the production
      get manage_casting_path
      box = doc.at_css("[data-casting-actions]")
      expect(box.text.squish).to include("1 person cast and not notified", production.name)
    end

    it "keeps past dates one click away" do
      old = date(-1)
      get manage_casting_path(filter: "past")
      expect(states).to eq(old.id => "past")
      expect(doc.at_css("[data-casting-list='past-dates']")).to be_present
    end

    it "says so when nothing is coming up" do
      get manage_casting_path
      expect(response.body).to include("Nothing to cast")
    end
  end

  describe "the Staffing offer" do
    let!(:bartender) { create(:role, production: production, name: "Bartender", position: 2, quantity: 1) }
    let!(:coming) { date(2).tap { |show| show.show_person_role_assignments.create!(role: bartender, assignable: bo) } }
    let!(:earlier) { date(-2).tap { |show| show.show_person_role_assignments.create!(role: bartender, assignable: bo) } }

    it "is made to an organization on Pro that is not using Staffing" do
      get manage_casting_path
      offer = doc.at_css("[data-staffing-offer='bartender']")
      expect(offer.text.squish).to include("“Bartender” is cast in one of your productions", "Schedule the bartender in Staffing?", "$5 per staff member per month", "Move it to Staffing", "Keep casting it")
    end

    it "is never made on Producer, to an organization already using Staffing, or to someone who is not an owner or manager" do
      org.house_roles.create!(name: "Sound")
      get manage_casting_path
      expect(doc.at_css("[data-staffing-offer]")).to be_nil

      org.house_roles.destroy_all
      allow_any_instance_of(Organization).to receive(:on_paid_plan?).and_return(false)
      get manage_casting_path
      expect(doc.at_css("[data-staffing-offer]")).to be_nil
    end

    it "remembers Keep casting it" do
      patch manage_staffing_offer_path("bartender"), params: { choice: "keep" }
      expect(response).to redirect_to(manage_casting_path)
      expect(org.reload.staffing_offers_kept).to eq([ "bartender" ])
      expect(bartender.reload).to be_present
      get manage_casting_path
      expect(doc.at_css("[data-staffing-offer]")).to be_nil
    end

    it "moves the coming dates to shifts, makes the people staff, and leaves the past as it was" do
      expect { patch manage_staffing_offer_path("bartender"), params: { choice: "move" } }.not_to change(ActionMailer::Base.deliveries, :count)

      house = org.house_roles.find_by!(name: "Bartender")
      shift = org.shifts.find_by!(house_role: house, source: coming)
      expect(shift).to have_attributes(starts_at: coming.date_and_time, ends_at: coming.ends_at, required_count: 1)
      expect(shift.assigned_people).to eq([ bo ])
      expect(org.organization_staff_members.find_by!(person: bo).house_roles).to eq([ house ])
      expect(response).to redirect_to(manage_staffing_scheduling_path(week_start: coming.date_and_time.to_date.beginning_of_week.iso8601))
      expect(flash[:notice]).to include("Bartender is in Staffing now.", "1 shift is on the schedule, and nobody has been notified.")

      # The role is gone from casting, and the coming date with it
      expect(production.roles.where(show_id: nil).pluck(:name)).to eq([ "Host" ])
      expect(coming.show_person_role_assignments.count).to eq(0)
      # The past date keeps who was cast, on its own copy of the role
      kept = earlier.reload.show_person_role_assignments.includes(:role).map { |one| [ one.role.name, one.assignable ] }
      expect(kept).to eq([ [ "Bartender", bo ] ])
      expect(StaffingFinalization.where(organization: org)).to be_empty
    end
  end
end
