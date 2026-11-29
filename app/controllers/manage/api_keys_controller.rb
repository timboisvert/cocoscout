# frozen_string_literal: true

module Manage
  # Organization settings → Integrations → Connected tools and the API
  # (plan: ~/.claude/plans/cocoscout-api.md). Owners and managers make a key
  # for each tool, see what it did, and revoke it. Tools like Claude connect
  # themselves (OauthController) and are listed and disconnected here too.
  # Keys come with Pro.
  class ApiKeysController < Manage::ManageController
    before_action :set_organization
    before_action :ensure_user_can_manage
    before_action :ensure_pro, only: :create
    before_action :set_key, only: %i[show destroy]

    # POST: the new key is shown once, in a modal on the Integrations page.
    def create
      raw = params.require(:api_key)
      key, token = ApiKey.issue!(organization: @organization, name: raw[:name].presence || "Unnamed key",
                                 access: raw[:access].presence_in(ApiKey::ACCESS) || "read",
                                 mode: raw[:mode].presence_in(ApiKey::MODES) || "live", created_by: Current.user)
      flash[:new_api_key_id] = key.id
      flash[:new_api_token] = token
      redirect_to integrations_path, status: :see_other
    rescue ActiveRecord::RecordInvalid => e
      redirect_to integrations_path, alert: e.record.errors.full_messages.to_sentence, status: :see_other
    end

    # The key's page: what it can do, and its last 30 days of calls.
    def show
      @requests = @key.api_requests.recent.limit(100)
      @counts = @key.api_requests.where(created_at: 30.days.ago..).group(Arel.sql("(status >= 400)")).count
      @orders_count = @key.ticket_orders.where.not(status: %w[pending expired]).count
    end

    # Revoke a key, or disconnect a connected tool: it stops working at once.
    def destroy
      @key.revoke!(by: Current.user)
      word = @key.connection? ? "Disconnected" : "Revoked"
      redirect_to integrations_path, notice: "#{word} #{@key.name}. It stopped working just now.", status: :see_other
    end

    private

    def set_organization
      @organization = Current.user.accessible_organizations.find(params[:id])
    end

    def ensure_user_can_manage
      return if @organization.manageable_by?(Current.user)

      redirect_to manage_organizations_path, alert: "You don't have permission to manage this organization"
    end

    def ensure_pro
      return if @organization.on_paid_plan?

      redirect_to integrations_path, alert: "API keys come with Pro.", status: :see_other
    end

    def set_key
      @key = @organization.api_keys.find(params[:key_id])
    end

    def integrations_path
      section_manage_organization_path(@organization, section: "integrations")
    end
  end
end
