# frozen_string_literal: true

require "rails_helper"

RSpec.describe "A new production", type: :request do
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
      expect(response).to redirect_to(manage_productions_path(new: 1))
    end
  end

  describe "the New production window" do
    it "opens on the productions list from every Add a production link" do
      set_up_org(pro: true)
      get manage_productions_wizard_path
      expect(response).to redirect_to(manage_productions_path(new: 1))
      follow_redirect!

      doc = Nokogiri::HTML(response.body)
      expect(doc.at_css("[data-controller='open-sheet'] #new-production")).to be_present
      expect(doc.at_css("#new-production-form")["action"]).to eq(manage_productions_wizard_create_path)
      expect(doc.css("#new-production-form input[name=who]").map { |radio| radio["value"] }).to eq(%w[ours visiting])
      expect(response.body).to include("Who puts it on?", "Dates, casting, tickets, and pay come next, in any order.")
    end

    it "does not open the window on an ordinary visit" do
      set_up_org(pro: true)
      get manage_productions_path
      expect(Nokogiri::HTML(response.body).at_css("[data-controller='open-sheet']")).to be_nil
    end

    it "creates the production from a name alone and lands on its page, with the next steps" do
      org = set_up_org(pro: true)
      post manage_productions_wizard_create_path, params: { name: "  Valentine’s  Burlesque ", who: "ours" }

      made = org.productions.find_by!(name: "Valentine’s Burlesque")
      expect(response).to redirect_to(manage_production_path(made))
      expect(made).to have_attributes(production_type: "in_house", next_steps: true, casting_state: :not_set_up, tickets_mode: "unset")

      follow_redirect!
      doc = Nokogiri::HTML(response.body)
      steps = doc.css("[data-production-next-steps] [data-next-step]")
      expect(steps.map { |step| [ step["data-next-step"], step["data-done"] ] }).to eq([ %w[dates false], %w[casting false], %w[tickets false], %w[pay false] ])
      expect(doc.at_css("[data-next-step=dates]").text).to include("Add dates")
      expect(doc.at_css("[data-next-step=pay]").text).to include("Set up pay", "Not needed")
    end

    it "needs a name" do
      org = set_up_org(pro: true)
      expect { post manage_productions_wizard_create_path, params: { name: " " } }.not_to change(org.productions, :count)
      expect(flash[:alert]).to eq("Enter a name for the production.")
    end

    it "sends a visiting production to its contract, and makes nothing" do
      org = set_up_org(pro: true)
      expect { post manage_productions_wizard_create_path, params: { name: "Touring Show", who: "visiting" } }.not_to change(org.productions, :count)
      expect(response).to redirect_to(manage_new_contract_wizard_path(production_name: "Touring Show"))
    end

    it "goes on to the new date when it was started from Create a show" do
      org = set_up_org(pro: true)
      get manage_productions_wizard_path(next: "show_wizard")
      expect(response).to redirect_to(manage_productions_path(new: 1, next: "show_wizard"))
      post manage_productions_wizard_create_path, params: { name: "Open Mic", next: "show_wizard" }
      expect(response).to redirect_to(manage_shows_wizard_path(org.productions.find_by!(name: "Open Mic")))
    end
  end

  describe "next steps" do
    let(:org) { set_up_org(pro: true) }
    let(:production) { org.productions.create!(name: "Improv Jam", next_steps: true) }

    def steps
      get manage_production_path(production)
      Nokogiri::HTML(response.body).css("[data-next-step]").to_h { |step| [ step["data-next-step"], step["data-done"] == "true" ] }
    end

    it "checks off each one as it is done, and goes when nothing is left" do
      create(:show, production: production, date_and_time: Time.zone.local(2027, 2, 13, 20))
      expect(steps).to eq("dates" => true, "casting" => false, "tickets" => false, "pay" => false)
      expect(response.body).to include("Saturday, February 13, 2027, at 8:00 PM")

      post manage_casting_setup_save_path(production), params: { way: "roles" }
      patch manage_production_skip_step_path(production, step: "pay")
      expect(production.reload.pays_performers).to be(false)
      expect(steps).to eq("dates" => true, "casting" => true, "tickets" => false, "pay" => true)

      production.update!(tickets_mode: "none")
      expect(steps).to eq({})
    end

    it "has no Pay step without Money, or when people aren't cast in it" do
      production.update!(casts_people: false)
      expect(steps.keys).to eq(%w[dates casting tickets])
    end

    it "is not on a production that was not made from the window" do
      production.update!(next_steps: false)
      expect(steps).to eq({})
    end
  end
end
