# frozen_string_literal: true

require "rails_helper"

# Access by section (OrganizationAccess): someone with a role on the team
# sees and changes what their roles give them, on every page of a section,
# and what stays the owner's and managers' stays theirs.
RSpec.describe "Access by section", type: :request do
  let(:organization) { create(:organization, :pro) }
  let(:user) { create(:user, password: "Password123!") }
  let!(:role) { create(:organization_role, user: user, organization: organization, company_role: "viewer") }

  before do
    post handle_signin_path, params: { email_address: user.email_address, password: "Password123!" }
  end

  def switch_org
    get manage_path
  end

  context "a bookkeeper" do
    before { role.apply_access!(roles: [ "bookkeeper" ]) }

    it "opens Money" do
      switch_org
      get manage_money_index_path
      expect(response).to have_http_status(:ok)
      get manage_money_financials_path
      expect(response).to have_http_status(:ok)
      get manage_money_books_path
      expect(response).to have_http_status(:ok)
      expect(response.body).to include("All your money, wherever it sits")
    end

    it "is kept out of Ticketing" do
      switch_org
      get manage_ticketing_path
      expect(response).to redirect_to(manage_path)
      expect(flash[:notice]).to include("isn't open to you")
    end

    it "can read Money settings but not change them" do
      switch_org
      get manage_money_settings_path
      expect(response).to have_http_status(:ok)
      patch manage_money_settings_notifications_path, params: { organization: { notify: "1" } }
      expect(response).to redirect_to(manage_path)
      expect(flash[:notice]).to include("not change it")
    end
  end

  context "a viewer without a grid" do
    it "keeps today's meaning: no Money" do
      switch_org
      get manage_money_index_path
      expect(response).to redirect_to(manage_path)
      expect(flash[:notice]).to include("managers")
    end
  end

  context "box office" do
    before do
      role.apply_access!(roles: [ "box_office" ])
      switch_org
    end

    it "opens Ticketing and its settings" do
      get manage_ticketing_path
      expect(response).to have_http_status(:ok)
      get manage_ticketing_settings_path
      expect(response).to have_http_status(:ok)
    end

    it "changes Ticketing" do
      patch manage_ticketing_settings_path, params: { ticketing_profile: { refund_policy: "No refunds." } }
      expect(flash[:notice].to_s).not_to include("managers")
      expect(flash[:notice].to_s).not_to include("not change it")
    end

    it "reads shows but doesn't change them, and never opens Newsletters" do
      get manage_shows_path
      expect(response).to have_http_status(:ok)
      post manage_locations_path, params: { location: { name: "The Annex" } }
      expect(flash[:notice]).to include("not change it")
      get manage_mailing_lists_path
      expect(response).to redirect_to(manage_path)
      expect(flash[:notice]).to include("isn't open to you")
    end

    it "doesn't get the form for a change it can't make, or the person search without something to manage" do
      production = create(:production, organization: organization)
      get edit_manage_production_path(production)
      expect(response).to redirect_to(manage_path)
      role.apply_access!(roles: [ "accountant" ])
      get manage_people_picker_search_path, params: { q: "ab" }
      expect(response).to redirect_to(manage_path)
    end

    it "uses the person search every section shares" do
      get manage_people_picker_search_path, params: { q: "ab" }
      expect(response).to have_http_status(:ok)
    end

    it "works the door as the box office" do
      expect(TicketingDoorAccess.level_for(user, organization)).to eq(:box_office)
    end
  end

  context "marketing" do
    before do
      role.apply_access!(roles: [ "marketing" ])
      switch_org
    end

    it "opens Newsletters and makes a list" do
      get manage_mailing_lists_path
      expect(response).to have_http_status(:ok)
      expect { post manage_newsletters_path, params: { mailing_list: { name: "Friends of the house" } } }
        .to change { organization.mailing_lists.where(name: "Friends of the house").count }.by(1)
    end

    it "sees Email credits and can buy them" do
      get manage_email_credits_path
      expect(response).to have_http_status(:ok)
      allow(EmailPackPurchase).to receive(:add_to_bill!).and_return(instance_double(FollowerEmailBlock, price_cents: 1000))
      allow(FollowerEmailBlock).to receive(:by_card?).and_return(false)
      post manage_email_packs_path, params: { packs: 1 }
      expect(EmailPackPurchase).to have_received(:add_to_bill!)
      expect(flash[:notice]).to include("goes on your next monthly bill")
    end

    it "is kept out of Ticketing, and has no door" do
      get manage_ticketing_path
      expect(response).to redirect_to(manage_path)
      expect(TicketingDoorAccess.level_for(user, organization)).to be_nil
    end
  end

  context "a show scheduler" do
    let!(:production) { create(:production, organization: organization, name: "Late Night") }

    before do
      role.apply_access!(roles: [ "show_scheduler" ])
      switch_org
    end

    it "changes a production and adds a location" do
      patch manage_production_path(production), params: { production: { name: "Later Night" } }
      expect(production.reload.name).to eq("Later Night")
      annex = { name: "The Annex", address1: "1 Side Street", city: "Chicago", state: "IL", postal_code: "60601" }
      expect { post manage_locations_path, params: { location: annex } }.to change { organization.locations.count }.by(1)
    end

    it "leaves archiving a production to the managers" do
      post archive_manage_production_path(production)
      expect(response).to redirect_to(manage_path)
      expect(flash[:notice]).to include("managers")
      expect(production.reload.archived_at).to be_nil
    end

    # Asked as JSON, so it's a 403 rather than a redirect to Home
    # (Sentry 4963fb53, 2026-12-13).
    it "never opens the team's page" do
      patch update_access_manage_team_path(id: organization.owner_id), params: { manager: true }, as: :json
      expect(response).to have_http_status(:forbidden)
    end
  end

  context "an education manager" do
    before do
      role.apply_access!(roles: [ "education_manager" ])
      switch_org
    end

    it "starts a course" do
      get manage_course_wizard_start_path
      expect(response).not_to redirect_to(manage_path)
    end
  end

  context "staffing to manage, set by hand" do
    before do
      role.apply_access!(roles: [], grants: { "staffing" => "manage" })
      switch_org
    end

    it "leaves paying people to the managers" do
      get manage_staffing_pay_path
      expect(response).to redirect_to(manage_path)
      expect(flash[:notice]).to include("managers")
    end
  end

  context "a role, and on one production's own team" do
    let!(:theirs) { create(:production, organization: organization, name: "Their show") }
    let!(:other) { create(:production, organization: organization, name: "Someone else's") }

    before do
      role.apply_access!(roles: [ "marketing" ])
      create(:production_permission, user: user, production: theirs, role: "manager")
      switch_org
    end

    it "still manages the production whose team they're on, and only that one" do
      patch manage_production_path(theirs), params: { production: { name: "Their show, renamed" } }
      expect(theirs.reload.name).to eq("Their show, renamed")
      patch manage_production_path(other), params: { production: { name: "Taken over" } }
      expect(other.reload.name).to eq("Someone else's")
      expect(flash[:notice]).to include("not change it")
    end
  end

  context "an invitation that carries roles" do
    let(:manager) { create(:user, password: "Password123!") }

    before do
      create(:organization_role, user: manager, organization: organization, company_role: "manager")
      post handle_signin_path, params: { email_address: manager.email_address, password: "Password123!" }
      switch_org
    end

    it "keeps the roles on a pending invitation, and gives them when it's accepted" do
      expect do
        post invite_manage_team_index_path, params: { team_invitation: { email: "dana@example.com" }, access: { roles: %w[marketing box_office] } }
      end.to change(TeamInvitation, :count).by(1)
      invitation = TeamInvitation.last
      expect(invitation.access_roles).to eq(%w[box_office marketing])
      expect(invitation.access_summary).to eq("Box office and Marketing")

      get signout_path
      post do_accept_manage_team_invitations_path(invitation.token), params: { password: "Password123!" }
      joined = OrganizationRole.joins(:user).find_by(organization: organization, users: { email_address: "dana@example.com" })
      expect(joined.company_role).to eq("viewer")
      expect(joined.access_labels).to eq([ "Box office", "Marketing" ])
      expect(joined.module_grants["ticketing"]).to eq("manage")
    end

    it "invites a manager" do
      post invite_manage_team_index_path, params: { team_invitation: { email: "lou@example.com" }, access: { manager: "1", roles: [ "marketing" ] } }
      invitation = TeamInvitation.last
      expect(invitation.manager_invite?).to be(true)
      expect(invitation.access_summary).to eq("Manager")
    end

    it "gives someone already on CocoScout their roles at once, and never takes any away" do
      person = create(:person, user: user, email: user.email_address)
      role.apply_access!(roles: [ "bookkeeper" ])
      post invite_manage_team_index_path, params: { team_invitation: { person_id: person.id }, access: { roles: [ "marketing" ] } }
      expect(role.reload.access_labels).to eq([ "Bookkeeper", "Marketing" ])
      expect(role.module_grants.values_at("books", "mailing_lists")).to eq(%w[manage manage])
    end
  end

  context "a manager changing someone's access" do
    let(:manager) { create(:user, password: "Password123!") }

    before do
      create(:organization_role, user: manager, organization: organization, company_role: "manager")
      post handle_signin_path, params: { email_address: manager.email_address, password: "Password123!" }
      switch_org
    end

    it "gives someone a role" do
      patch update_access_manage_team_path(id: user.id), params: { manager: false, roles: [ "accountant" ] }, as: :json
      expect(response).to have_http_status(:ok)
      expect(role.reload.access_roles).to eq([ "accountant" ])
      expect(role.module_grants["books"]).to eq("view")
      expect(JSON.parse(response.body)["label"]).to eq("Accountant")
    end

    it "gives someone two roles" do
      patch update_access_manage_team_path(id: user.id), params: { manager: false, roles: %w[marketing box_office] }, as: :json
      expect(role.reload.access_labels).to eq([ "Box office", "Marketing" ])
      expect(role.module_grants.values_at("ticketing", "mailing_lists", "door")).to eq(%w[manage manage manage])
    end

    it "saves a grid changed by hand" do
      patch update_access_manage_team_path(id: user.id),
            params: { manager: false, roles: [], grants: { books: "manage", ticketing: "view", productions: "none" } }, as: :json
      expect(response).to have_http_status(:ok)
      expect(role.reload.module_grants).to eq({ "productions" => "view", "books" => "manage", "ticketing" => "view" })
      expect(role.access_labels).to eq([ "Custom" ])
    end

    it "makes someone a manager" do
      patch update_access_manage_team_path(id: user.id), params: { manager: true, roles: [ "marketing" ] }, as: :json
      expect(role.reload.company_role).to eq("manager")
      expect(role.access_roles).to eq([])
    end

    it "opens the access sheet with the roles to tick" do
      role.apply_access!(roles: [ "marketing" ])
      get permissions_manage_team_path(id: user.id), headers: { "X-Requested-With" => "XMLHttpRequest" }
      expect(response).to have_http_status(:ok)
      expect(response.body).to include("Box office").and include("Fine-tune").and include("Working the door")
      expect(response.body).to match(/value="marketing" checked/)
    end

    it "shows the People section with the access chip" do
      role.apply_access!(roles: %w[bookkeeper marketing])
      get section_manage_organization_path(organization, section: "team")
      expect(response.body).to include("Bookkeeper").and include("Marketing")
      expect(response.body).to include("People")
      expect(response.body).to include("What will they do at")
    end
  end
end
