# frozen_string_literal: true

module Manage
  class OrganizationsController < Manage::ManageController
    before_action :set_organization, only: %i[ show update destroy transfer_ownership remove_logo confirm_delete time_zone change_time_zone ]
    skip_before_action :show_manage_sidebar, only: %i[ new create index ]
    before_action :ensure_user_is_owner, only: %i[destroy transfer_ownership confirm_delete]
    before_action :ensure_user_can_manage, only: %i[ show update remove_logo time_zone change_time_zone ]

    def index
      # Management screen - list all organizations with management options
      @organizations = Current.user.accessible_organizations.includes(:owner, :productions, :users).order(:name)

      # Add role information for each organization
      @organization_roles = {}
      @organizations.each do |org|
        @organization_roles[org.id] = org.role_for(Current.user)
      end
    end

    # The organization page is a settings page: each topic is a routed section,
    # so only that section's data loads and links name the section they want.
    SECTIONS = %w[basic team locations visual_assets integrations billing services agreements danger].freeze
    # The headings the sections sit under in the side list and the phone's
    # sheet (SectionNavHelper#section_groups).
    SECTION_GROUPS = { "basic" => "Organization", "team" => "Organization", "locations" => "Organization", "visual_assets" => "Organization",
                       "integrations" => "Account", "billing" => "Account", "services" => "Business", "agreements" => "Business" }.freeze
    SECTION_LABELS = {
      "basic" => "Basic Information",
      "team" => "People",
      "locations" => "Locations",
      "services" => "Services",
      "visual_assets" => "Visual Assets",
      "integrations" => "Integrations",
      "agreements" => "Agreements",
      "billing" => "Billing & Plan",
      "danger" => "Danger Zone"
    }.freeze
    DEFAULT_SECTION = "basic"

    def show
      @role = @organization.role_for(Current.user)
      @is_owner = @organization.owned_by?(Current.user)
      @section = requested_section
      return if performed?

      load_section_data
    end

    def new
      @organization = Organization.new
    end

    def create
      @organization = Organization.new(organization_params)
      @organization.owner = Current.user

      if @organization.save
        # Assign creator as manager via organization role
        OrganizationRole.create!(user: Current.user, organization: @organization, company_role: "manager")

        ensure_person_in_organization!(@organization)

        # Set as current organization
        session[:current_organization_id] ||= {}
        session[:current_organization_id][Current.user&.id.to_s] = @organization.id

        # If they chose Pro at signup, take them straight into checkout. The org
        # stays on the free tier until Stripe confirms the subscription.
        if params[:plan] == "pro"
          interval = %w[month year].include?(params[:interval]) ? params[:interval] : "year"
          redirect_to manage_billing_path(upgrade: interval) and return
        end

        redirect_to_intent_or(manage_path, notice: "#{@organization.name} was successfully created")
      else
        render :new, status: :unprocessable_content
      end
    end

    def update
      # A new time zone on an organization with times already entered goes to
      # its own page first: keep the clock or keep the moment (Tim,
      # 2026-11-22; OrganizationTimeZoneChange). Everything else saves now.
      attrs = organization_params
      new_zone = attrs[:time_zone].presence
      if new_zone && new_zone != @organization.time_zone && OrganizationTimeZoneChange.preview(@organization, to: new_zone)[:counts].any?
        attrs = attrs.except(:time_zone)
        if @organization.update(attrs)
          return redirect_to time_zone_manage_organization_path(@organization, to: new_zone), status: :see_other
        end
      end

      if @organization.update(attrs)
        redirect_to manage_organization_path(@organization), notice: "Organization was successfully updated",
                                                             status: :see_other
      else
        # Re-setup show page instance variables for rendering
        @role = @organization.role_for(Current.user)
        @is_owner = @organization.owned_by?(Current.user)
        @team_members = @organization.users.includes(:default_person, :organization_roles)
        @team_invitations = @organization.team_invitations.pending_for_team
        @locations = @organization.locations.active.order(:created_at)
        @team_invitation = TeamInvitation.new
        @productions = @organization.productions.active.order(:name)
        @agreement_templates = @organization.agreement_templates.order(:name)
        render :show, status: :unprocessable_content
      end
    end

    # What changing to params[:to] would move, and the two choices.
    def time_zone
      @to = ActiveSupport::TimeZone[params[:to].to_s]
      return redirect_to(manage_organization_path(@organization), alert: "That isn't a time zone we know.") unless @to

      @preview = OrganizationTimeZoneChange.preview(@organization, to: @to.name)
    end

    def change_time_zone
      zone = ActiveSupport::TimeZone[params[:to].to_s]
      keep = params[:keep].presence_in(%w[clock moment])
      return redirect_to(manage_organization_path(@organization), alert: "Choose how to change the time zone.") unless zone && keep

      OrganizationTimeZoneChange.apply!(@organization, to: zone.name, keep: keep)
      notice = keep == "clock" ? "Time zone changed to #{zone.name}. Every time you entered reads as it did." : "Time zone changed to #{zone.name}. Times now show in #{zone.name}."
      redirect_to manage_organization_path(@organization), notice: notice, status: :see_other
    end

    def destroy
      name = @organization.name
      @organization.destroy!

      # Clear from session if it was current
      session[:current_organization_id]&.delete(Current.user.id.to_s)

      redirect_to manage_organizations_path, notice: "#{name} was successfully deleted", status: :see_other
    end

    def remove_logo
      @organization.logo.purge
      redirect_back fallback_location: manage_organization_path(@organization), notice: "Logo removed successfully"
    end

    def confirm_delete
      @stats = {
        productions: @organization.productions.count,
        shows: @organization.productions.joins(:shows).count,
        people: @organization.people.count,
        groups: @organization.groups.count,
        locations: @organization.locations.count,
        team_members: @organization.users.count
      }
    end

    def transfer_ownership
      new_owner = User.find(params[:new_owner_id]) # rubocop:disable CocoScout/UnscopedFind -- new owner verified as a manager of @organization immediately below

      # Ensure new owner has manager role
      unless @organization.organization_roles.exists?(user: new_owner, company_role: "manager")
        redirect_to manage_organization_path(@organization), alert: "New owner must be a manager first"
        return
      end

      @organization.update!(owner: new_owner)
      redirect_to manage_organization_path(@organization),
                  notice: "Ownership transferred to #{new_owner.person&.name || new_owner.email_address}"
    end

    def setup_guide; end

    private

    # Danger Zone is the owner's alone, so it isn't even in the strip for anyone
    # else. Services are Pro and, unlike other Pro tabs, absent without it (Tim,
    # 2026-10-16): they only set up contracts and staffing, so there's nothing
    # to pitch on their own.
    def available_sections
      hidden = []
      hidden << "danger" unless @is_owner
      hidden << "services" unless @organization.feature_available?(:services)
      SECTIONS - hidden
    end

    def sections
      available_sections.map do |key|
        section = { key: key, label: SECTION_LABELS[key], group: SECTION_GROUPS[key], danger: key == "danger",
                    path: section_manage_organization_path(@organization, section: key) }
        # Performer agreements are Pro: the tab says so, and wears the padlock
        # when the plan doesn't include them.
        if key == "agreements"
          section[:feature] = :agreements
          section[:locked] = !@organization.feature_available?(:agreements)
        end
        section[:feature] = :services if key == "services"
        section
      end
    end
    helper_method :sections

    def requested_section
      section = params[:section].presence || DEFAULT_SECTION
      return section if section.in?(available_sections)

      redirect_to manage_organization_path(@organization)
      DEFAULT_SECTION
    end

    def load_section_data
      case @section
      when "team"
        @team_members = @organization.users.includes(:default_person, :organization_roles)
        @team_invitations = @organization.team_invitations.pending_for_team
        @team_invitation = TeamInvitation.new
      when "locations"
        # Archived locations sit behind the list's own filter, where they
        # can be restored.
        @archived_locations_count = @organization.locations.archived.count
        @showing_archived_locations = params[:archived] == "1" && @archived_locations_count.positive?
        scope = @showing_archived_locations ? @organization.locations.archived : @organization.locations.active
        @locations = scope.includes(:location_spaces).order(:created_at)
      when "services"
        @house_services = @organization.house_services.ordered.includes(:house_roles)
        @house_roles = @organization.house_roles.active.ordered
      when "visual_assets"
        # What every production is expected to have (AssetSpec; Tim,
        # 2026-11-19), with the three built-ins made the first time.
        @asset_specs = AssetSpec.for(@organization).to_a
      when "integrations"
        @square = @organization.integrations.square.first
        @last_pull = @square&.register_pulls&.recent&.first
        @google_calendar = @organization.integrations.google_calendar.first
        @website_forms = @organization.website_forms.order(:created_at).to_a
        # Connected tools and the API (plan: ~/.claude/plans/cocoscout-api.md).
        @api_keys = @organization.api_keys.active.keys.includes(:created_by_user).order(:created_at)
        @api_connections = @organization.api_keys.active.connections.includes(:created_by_user).order(:created_at)
        @webhook_count = @organization.webhook_endpoints.enabled.count
        @new_api_key = @organization.api_keys.find_by(id: flash[:new_api_key_id]) if flash[:new_api_token]
      when "agreements"
        @agreement_templates = @organization.agreement_templates.order(:name)
      when "danger"
        # Transfer Ownership only offers itself when there's someone to transfer to.
        @team_members = @organization.users.includes(:default_person, :organization_roles)
      end
    end

    def set_organization
      @organization = Organization.find(params[:id]) # rubocop:disable CocoScout/UnscopedFind -- ensure_user_can_manage/ensure_user_is_owner before_action gates access
    end

    def organization_params
      params.expect(organization: %i[name logo time_zone])
    end

    def ensure_user_is_owner
      return if @organization.owned_by?(Current.user)

      redirect_to manage_organizations_path, alert: "Only the owner can perform this action"
    end

    def ensure_user_can_manage
      return if @organization.manageable_by?(Current.user)

      redirect_to manage_organizations_path, alert: "You don't have permission to manage this organization"
    end
  end
end
