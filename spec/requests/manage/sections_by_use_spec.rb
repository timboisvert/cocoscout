# frozen_string_literal: true

require "rails_helper"

# A section shows by use, not by plan (Tim, 2026-12-04, after looking as The
# Holly Problem, on Pro with one Stars & Garters contract and nothing of its
# own: "she's not doing her own staffing, well, then she shouldn't be seeing
# all this. She should have to say I want to start staffing"). OpenSections.
RSpec.describe "Sections by use", type: :request do
  let(:password) { "Password123!" }
  let(:owner) { create(:user, password: password) }

  def sign_in(user)
    post handle_signin_path, params: { email_address: user.email_address, password: password }
  end

  def side_list_groups
    doc = Nokogiri::HTML(response.body)
    text = doc.text.squish
    # The side list ends at the mode switch; the page follows it.
    main, more = text.split("Exit production mode", 2).first.split("More tools", 2)
    [ main.to_s, more.to_s ]
  end

  context "on Pro, with nothing started" do
    let!(:organization) { create(:organization, :pro, owner: owner, started_sections: []) }
    let!(:owner_role) { create(:organization_role, :manager, user: owner, organization: organization) }

    before { sign_in(owner) }

    it "opens each section as what it is, with one button to start using it and nothing to pay" do
      { manage_staffing_index_path => [ "staffing", "Schedule and pay staff of your own", "$5 per staff member per month" ],
        manage_ticketing_path => [ "ticketing", "Sell tickets of your own", "50¢ per paid ticket" ],
        manage_contracts_path => [ "contracts", "Write contracts of your own", "Included in Pro." ],
        manage_reports_path => [ "reports", "Start using Reports", "Included in Pro." ] }.each do |path, (feature, button, cost)|
        get path
        expect(response).to have_http_status(:ok)
        expect(response.body).to include(%(data-open-section="#{feature}"), %(data-start-section="#{feature}"), button, cost)
        expect(response.body).to include(manage_start_section_path(feature: feature))
        expect(response.body).not_to include("data-pro-callout=", "See what Pro adds")
      end
    end

    it "keeps the side list on that page, with the section under More tools" do
      get manage_staffing_index_path
      main, more = side_list_groups
      expect(main).to include("Shows & Events")
      expect(more).to include("Staffing", "Ticketing", "Money", "Contracts", "Reports", "Mailing lists")
    end

    it "opens the whole section once the button is pressed, and only that section" do
      post manage_start_section_path(feature: "staffing")
      expect(response).to redirect_to(manage_staffing_index_path)
      expect(organization.reload.started_sections).to eq([ "staffing" ])

      get manage_staffing_index_path
      expect(response.body).not_to include("data-open-section=")
      main, more = side_list_groups
      expect(main).to include("Staffing")
      expect(more).to include("Ticketing", "Money")
      expect(more).not_to include("Staffing")
    end

    it "opens a section in full, with nothing pressed, once the organization has its own things there" do
      create(:contractor, organization: organization)

      get manage_contracts_path
      expect(response).to have_http_status(:ok)
      expect(response.body).not_to include("data-open-section=")
      expect(organization.reload.started_sections).to eq([ "contracts" ])
    end

    it "lets every other page of a section, and every change, through" do
      get manage_staffing_scheduling_path
      expect(response.body).not_to include("data-open-section=")
    end

    it "opens Reports once Money is in use" do
      post manage_start_section_path(feature: "money")
      get manage_reports_path
      expect(response.body).not_to include("data-open-section=")
    end

    it "starts nothing that isn't a section" do
      post manage_start_section_path(feature: "casting_table")
      expect(response).to redirect_to(manage_path)
      expect(organization.reload.started_sections).to be_empty
    end
  end

  context "on the Producer plan" do
    let!(:organization) { create(:organization, owner: owner) }
    let!(:owner_role) { create(:organization_role, :manager, user: owner, organization: organization) }

    before { sign_in(owner) }

    it "gives the section's own page its side list" do
      get manage_staffing_index_path
      expect(response).to be_an_open_section_page("staffing")
      main, more = side_list_groups
      expect(main).to include("Shows & Events")
      expect(more).to include("Staffing")
      expect(response.body).not_to include("data-start-section=")
    end

    it "starts nothing when the way in is posted to: only Pro can" do
      post manage_start_section_path(feature: "staffing")
      expect(organization.reload.started_sections).to be_empty

      get manage_staffing_index_path
      expect(response).to be_an_open_section_page("staffing")
    end
  end

  # Tim, 2026-12-04: an organization that stops paying for Pro keeps its
  # own past things, read-only, with "Start Pro again".
  context "after leaving Pro, with its own contracts from before" do
    let!(:organization) { create(:organization, owner: owner) }
    let!(:owner_role) { create(:organization_role, :manager, user: owner, organization: organization) }
    let!(:contractor) { create(:contractor, organization: organization, name: "Dana Whitfield") }

    before { sign_in(owner) }

    it "opens the section to read, under a line that says so, and keeps it in the main list" do
      get manage_contracts_path
      expect(response).to have_http_status(:ok)
      expect(response.body).to include(%(data-read-only-section="contracts"), "Contracts is read-only.", "Start Pro again")
      expect(response.body).not_to include("data-open-section=")
      main, more = side_list_groups
      expect(main).to include("Contracts")
      expect(more).to include("Staffing")

      get manage_contractor_path(contractor)
      expect(response).to have_http_status(:ok)
      expect(response.body).to include("Dana Whitfield", %(data-read-only-section="contracts"))
    end

    it "sends a change, and a new thing, back with the reason" do
      post manage_contract_templates_path, params: { contract_template: { name: "x" } }
      expect(response).to redirect_to(manage_contracts_path)
      expect(flash[:notice]).to eq("Contracts is read-only until #{organization.name} is on Pro again.")
      expect(organization.contract_templates.count).to eq(0)

      get new_manage_contractor_path
      expect(response).to redirect_to(manage_contracts_path)
    end

    it "leaves a section it never used as it was: what it is, and what Pro adds" do
      get manage_staffing_index_path
      expect(response).to be_an_open_section_page("staffing")
      expect(response.body).not_to include("data-read-only-section=")
    end

    it "is the whole section again, with nothing above it, once it is on Pro" do
      organization.update!(comped_indefinitely: true)
      get manage_contracts_path
      expect(response.body).not_to include("data-read-only-section=", "data-open-section=")
    end
  end

  context "with a contract another organization wrote" do
    let!(:venue) { create(:organization, :pro, name: "Stars and Garters") }
    let!(:person) { create(:person, user: owner).tap { |p| owner.update!(default_person: p) } }
    let!(:contractor) { create(:contractor, organization: venue, person: person, name: "The Holly Problem") }
    let!(:production) { create(:production, organization: venue, production_type: "third_party", name: "The Holly Problem") }
    let!(:contract) do
      create(:contract, :active, organization: venue, production: production, contractor: contractor,
                                 contractor_name: contractor.name, contractor_email: contractor.email)
    end
    let(:theirs) { Organization.find_by!(owner: owner) }

    before do
      sign_in(owner)
      get manage_welcome_path
    end

    it "on the Producer plan, shows only that contract, and one line that names Pro" do
      get manage_contracts_path
      expect(response).to redirect_to(manage_contracts_with_you_path)
      follow_redirect!
      expect(response.body).to include("Write contracts of your own with Pro", %(data-upgrade-feature="contracts"))
      expect(response.body).not_to include(manage_start_section_path(feature: "contracts"), "Want to write contracts of your own?")
    end

    context "on Pro" do
      before { theirs.update!(comped_indefinitely: true) }

      it "shows only that contract, in the main list, with a button that opens the whole section" do
        get manage_contracts_path
        expect(response).to redirect_to(manage_contracts_with_you_path)
        follow_redirect!
        expect(response.body).to include("Write contracts of your own", manage_start_section_path(feature: "contracts"))
        expect(response.body).not_to include("with Pro", "data-pro-callout=")
        main, more = side_list_groups
        expect(main).to include("Contracts")
        expect(more).to include("Staffing")
        expect(more).not_to include("Contracts")
      end

      it "opens the whole section, with the contract a page inside it, once the button is pressed" do
        post manage_start_section_path(feature: "contracts")
        expect(response).to redirect_to(manage_contracts_path)

        get manage_contracts_path
        expect(response).to have_http_status(:ok)
        expect(response.body).to include("Contracts with you")

        get manage_contracts_with_you_path
        expect(response.body).not_to include(manage_start_section_path(feature: "contracts"))
      end
    end
  end

  describe "the Producer plan's events per month" do
    it "doesn't count a date that follows another organization's contract" do
      organization = create(:organization)
      production = create(:production, organization: organization)
      venue_production = create(:production, organization: create(:organization, :pro), production_type: "third_party")
      night = Time.current.beginning_of_month + 14.days + 20.hours
      theirs = create(:show, production: venue_production, date_and_time: night)
      create(:show, production: production, linked_show: theirs, following_contract: true, date_and_time: night)
      create(:show, production: production, date_and_time: night + 1.day)

      expect(organization.events_in_month(night).count).to eq(1)
    end
  end
end
