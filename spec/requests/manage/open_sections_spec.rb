# frozen_string_literal: true

require "rails_helper"

# Every section opens on every plan (Tim, 2026-11-30): no Pro walls. A
# section with nothing in it yet opens its own page (what it is, and what
# Pro adds), and sits under "More tools" in the side list.
RSpec.describe "Open sections", type: :request do
  let(:password) { "Password123!" }
  let(:owner) { create(:user, password: password) }
  let!(:owner_role) { create(:organization_role, :manager, user: owner, organization: organization) }

  def sign_in(user)
    post handle_signin_path, params: { email_address: user.email_address, password: password }
  end

  context "on the Producer plan" do
    let!(:organization) { create(:organization, owner: owner) }

    before { sign_in(owner) }

    # Newsletters is on every plan (its step 3; Tim, 2026-12-06): the whole
    # section, with nothing about Pro on it.
    it "opens Newsletters in full" do
      get manage_mailing_lists_path
      expect(response).to have_http_status(:ok)
      doc = Nokogiri::HTML(response.body)
      expect(doc.at_css("[data-first-email]")).to be_present
      expect(doc.text).to include("New email", "Followers", "Segments", "Templates", "Email credits")
      expect(response.body).not_to include("with Pro")
      expect(response.body).not_to include(%(data-upgrade-feature="mailing_lists"))
      [ manage_newsletter_followers_path, manage_follower_emails_path, manage_email_credits_path ].each do |path|
        get path
        expect(response).to have_http_status(:ok)
        expect(response.body).not_to include("with Pro")
      end
      get manage_newsletter_followers_path
      doc = Nokogiri::HTML(response.body)
      expect(doc.at_css("[data-lists]")).to be_present
      expect(doc.text).to include("New email", "Add people", "New list")
    end

    it "opens each section's own page, with what Pro adds there and no wall" do
      { manage_ticketing_path => [ "ticketing", "Want to sell tickets of your own?" ],
        manage_contracts_path => [ "contracts", "Want to write contracts of your own?" ],
        manage_money_index_path => [ "money", "Want to keep books of your own and pay your people?" ],
        manage_reports_path => [ "reports", "Want reports on everything you run?" ],
        manage_staffing_index_path => [ "staffing", "Want to schedule and pay staff of your own?" ] }.each do |path, (feature, question)|
        get path
        expect(response).to be_an_open_section_page(feature)
        expect(response.body).to include(question)
        expect(response.body).to include(%(data-upgrade-feature="#{feature}"))
        expect(response.body).not_to include("Pro feature")
      end
    end

    it "says what will appear in a section that fills from other organizations" do
      get manage_ticketing_path
      expect(response.body).to include("Nobody is selling tickets for your shows yet")
      expect(response.body).to include("Work the door with your phone")
    end

    it "lists every section under More tools, with nothing locked" do
      get manage_path
      expect(response.body).to include("More tools")
      %w[Ticketing Staffing Money Contracts Reports].each { |label| expect(response.body).to include(label) }
      expect(response.body).not_to include('aria-label="Pro feature"')
    end

    it "still refuses a change, and a JSON request" do
      post manage_contract_templates_path, params: { contract_template: { name: "x" } }
      expect(response).to have_http_status(:payment_required)

      get manage_money_index_path, as: :json
      expect(response).to have_http_status(:payment_required)
    end

    it "keeps the managers' sections for managers" do
      member = create(:user, password: password)
      create(:organization_role, user: member, organization: organization, company_role: "member")
      get signout_path
      sign_in(member)

      get manage_money_index_path
      expect(response).to redirect_to(manage_path)
    end
  end

  context "on Pro, using every section" do
    let!(:organization) { create(:organization, :pro, owner: owner) }

    before { sign_in(owner) }

    it "has no More tools: every section is in the main list" do
      # Sign-ups and Courses sit by use too (Tim, 2026-12-06): this
      # organization has one of each.
      production = create(:production, organization: organization)
      create(:sign_up_form, production: production)
      create(:course_offering, production: create(:production, organization: organization, production_type: "course"))

      get manage_path
      expect(response.body).not_to include("More tools")
      expect(response.body).to include("Ticketing")
    end

    it "keeps Sign-ups and Courses under More tools until it has one of each" do
      get manage_path
      expect(response.body).to include("More tools")
      expect(response.body).to include("Ticketing")
    end
  end
end
