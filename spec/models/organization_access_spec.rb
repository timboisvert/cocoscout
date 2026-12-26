# frozen_string_literal: true

require "rails_helper"

RSpec.describe OrganizationAccess do
  let(:organization) { create(:organization) }
  let(:user) { create(:user) }

  describe ".level" do
    it "gives the owner everything" do
      expect(described_class.level(organization.owner, organization, :books)).to eq("manage")
    end

    it "gives a manager everything" do
      create(:organization_role, user: user, organization: organization, company_role: "manager")
      expect(described_class.level(user, organization, :payouts)).to eq("manage")
      expect(described_class.governed?(user, organization)).to be(false)
    end

    it "reads a viewer without grants the old way: free modules to view, no Pro" do
      create(:organization_role, user: user, organization: organization, company_role: "viewer")
      expect(described_class.level(user, organization, :shows)).to eq("view")
      expect(described_class.level(user, organization, :books)).to eq("none")
      expect(described_class.governed?(user, organization)).to be(false)
    end

    it "reads a viewer with a role from the grid the role gives" do
      role = create(:organization_role, user: user, organization: organization, company_role: "viewer")
      role.apply_access!(roles: [ "bookkeeper" ])
      expect(described_class.governed?(user, organization)).to be(true)
      expect(described_class.level(user, organization, :books)).to eq("manage")
      expect(described_class.level(user, organization, :payouts)).to eq("view")
      expect(described_class.level(user, organization, :ticketing)).to eq("none")
      expect(described_class.level(user, organization, :productions)).to eq("view")
      expect(described_class.money_level(user, organization)).to eq("manage")
      expect(role.access_label).to eq("Bookkeeper")
    end

    it "gives someone off the team nothing" do
      expect(described_class.level(user, organization, :shows)).to eq("none")
    end
  end

  describe "roles and apply_access!" do
    let(:role) { create(:organization_role, user: user, organization: organization, company_role: "viewer") }

    it "gives several roles the most any of them gives" do
      grid = described_class.grants_for_roles(%w[marketing box_office])
      expect(grid["ticketing"]).to eq("manage")
      expect(grid["mailing_lists"]).to eq("manage")
      expect(grid["shows"]).to eq("view")
      expect(grid["books"]).to eq("none")
      expect(described_class.grants_for_roles(%w[accountant bookkeeper])["books"]).to eq("manage")
    end

    it "keeps only real roles, in the order they're listed" do
      expect(described_class.normalize_roles(%w[marketing nonsense manager box_office marketing])).to eq(%w[box_office marketing])
    end

    it "names each role a person holds" do
      role.apply_access!(roles: %w[marketing box_office])
      expect(role.reload.access_roles).to eq(%w[box_office marketing])
      expect(role.access_labels).to eq([ "Box office", "Marketing" ])
      expect(role.access_label).to eq("Box office and Marketing")
      expect(role.access_fine_tuned?).to be(false)
    end

    it "says Custom when the grid was changed by hand" do
      role.apply_access!(roles: [ "marketing" ], grants: described_class.grants_for_roles([ "marketing" ]).merge("ticketing" => "view"))
      expect(role.access_fine_tuned?).to be(true)
      expect(role.access_labels).to eq([ "Marketing", "Custom" ])
      expect(described_class.level(user, organization, :ticketing)).to eq("view")

      role.apply_access!(roles: [], grants: { "books" => "view" })
      expect(role.access_labels).to eq([ "Custom" ])
    end

    it "leaves a plain viewer a plain viewer" do
      role.apply_access!(roles: [])
      expect(role.reload.module_grants).to eq({})
      expect(role.access_labels).to eq([ "Viewer" ])
      role.apply_access!(roles: [], grants: described_class.viewer_grid)
      expect(role.reload.module_grants).to eq({})
      expect(described_class.governed?(user, organization)).to be(false)
    end

    it "keeps Home and productions at least view" do
      expect(described_class.normalize({ "productions" => "none", "books" => "manage", "bogus" => "manage" }))
        .to eq({ "productions" => "view", "books" => "manage" })
    end

    it "turns a manager into a viewer with a role, and back" do
      role.update!(company_role: "manager")
      role.apply_access!(roles: [ "box_office" ])
      expect(role.reload.company_role).to eq("viewer")
      expect(role.module_grants["door"]).to eq("manage")
      role.apply_access!(manager: true)
      expect(role.reload.company_role).to eq("manager")
      expect(role.module_grants).to eq({})
      expect(role.access_roles).to eq([])
      expect(role.access_labels).to eq([ "Manager" ])
    end
  end

  # One rule everywhere: a page under Manage belongs to a section, or is
  # named with the reason it doesn't. A new controller that is in neither
  # list fails here, so no page is left to whatever check it happens to have.
  describe "Donations, a section of its own (1.6)" do
    let(:user) { create(:user) }
    let!(:role) { create(:organization_role, user: user, organization: organization, company_role: "viewer") }

    it "gives a Fundraising role donations without the rest of Ticketing or Money" do
      role.apply_access!(roles: [ "fundraising" ])
      expect(described_class.level(user, organization, :donations)).to eq("manage")
      expect(described_class.level(user, organization, :ticketing)).to eq("none")
      expect(described_class.level(user, organization, :books)).to eq("none")
      expect(described_class.money_level(user, organization)).to eq("none")
      expect(described_class.role_level_for_controller(user, organization, "manage/donation_campaigns")).to eq("manage")
      expect(described_class.role_level_for_controller(user, organization, "manage/funds")).to eq("manage")
    end

    it "gives a Board member the books and donations to read, and nothing to change" do
      role.apply_access!(roles: [ "board_member" ])
      expect(described_class::MODULE_KEYS.map { |key| described_class.level(user, organization, key) }).not_to include("manage")
      expect(described_class.level(user, organization, :books)).to eq("view")
      expect(described_class.level(user, organization, :donations)).to eq("view")
      expect(described_class.level(user, organization, :payouts)).to eq("none")
      expect(described_class.level(user, organization, :staffing)).to eq("none")
    end

    it "keeps Donations with Ticketing for a grid kept before it was a section" do
      role.update!(access_roles: [], module_grants: { "productions" => "view", "ticketing" => "manage" })
      expect(described_class.level(user, organization, :donations)).to eq("manage")
      role.update!(module_grants: { "productions" => "view", "ticketing" => "manage", "donations" => "none" })
      expect(described_class.level(user, organization, :donations)).to eq("none")
    end

    it "offers the two nonprofit roles only to a nonprofit" do
      expect(described_class.role_keys_for(organization)).not_to include("board_member", "fundraising")
      organization.nonprofit_status.answer!(true, by: organization.owner, details: { kind: "c3" })
      expect(described_class.role_keys_for(organization.reload)).to include("board_member", "fundraising")
    end
  end

  describe "every manage controller" do
    let(:controllers) do
      Dir[Rails.root.join("app/controllers/manage/**/*_controller.rb")].map do |file|
        file.delete_prefix("#{Rails.root.join('app/controllers')}/").delete_suffix("_controller.rb")
      end
    end

    it "belongs to a section or is named in UNSECTIONED" do
      homeless = controllers.reject do |path|
        described_class.module_for_controller(path) || described_class::UNSECTIONED.key?(path)
      end
      expect(homeless).to eq([]), "Give each a section in OrganizationAccess::MODULE_BY_CONTROLLER, or name it in UNSECTIONED with the reason: #{homeless.join(', ')}"
    end

    it "is named once, and every name is a real controller" do
      named = described_class::MODULE_BY_CONTROLLER.keys + described_class::UNSECTIONED.keys
      expect(named - controllers).to eq([])
      expect(described_class::MODULE_BY_CONTROLLER.keys & described_class::UNSECTIONED.keys - [ "manage/money" ]).to eq([])
      expect(described_class::MODULE_BY_CONTROLLER.values.uniq - described_class::MODULE_KEYS).to eq([])
    end
  end

  describe ".role_level_for_controller" do
    it "is the role's level on a page of a section, and nil where a role doesn't decide" do
      role = create(:organization_role, user: user, organization: organization, company_role: "viewer")
      role.apply_access!(roles: [ "box_office" ])
      expect(described_class.role_level_for_controller(user, organization, "manage/ticket_orders")).to eq("manage")
      expect(described_class.role_level_for_controller(user, organization, "manage/shows")).to eq("view")
      expect(described_class.role_level_for_controller(user, organization, "manage/mailing_lists")).to eq("none")
      expect(described_class.role_level_for_controller(user, organization, "manage/team")).to be_nil
      expect(described_class.role_level_for_controller(organization.owner, organization, "manage/ticket_orders")).to be_nil
    end
  end
end
