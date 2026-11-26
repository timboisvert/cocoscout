# frozen_string_literal: true

module Manage
  # Organization settings → Integrations → Webhooks: where the organization's
  # servers hear about sales, refunds, check-ins, and followers as they
  # happen (WebhookEndpoint), and how each delivery went.
  class WebhookEndpointsController < Manage::ManageController
    before_action :set_organization
    before_action :ensure_user_can_manage
    before_action :ensure_pro, only: %i[create update test]
    before_action :set_endpoint, only: %i[update destroy test]

    def index
      @endpoints = @organization.webhook_endpoints.order(:created_at)
      @deliveries = WebhookDelivery.where(webhook_endpoint_id: @endpoints.map(&:id)).recent.limit(50).includes(:webhook_endpoint)
      @new_secret_endpoint = @endpoints.find { |e| e.id == flash[:new_webhook_id] }
    end

    def create
      raw = params.require(:webhook_endpoint)
      events = Array(raw[:events]).compact_blank & WebhookEndpoint::EVENTS
      endpoint = @organization.webhook_endpoints.new(url: raw[:url].to_s.strip, description: raw[:description].to_s.squish.presence,
                                                     events: events, created_by_user: Current.user)
      if endpoint.save
        flash[:new_webhook_id] = endpoint.id
        redirect_to webhooks_path, notice: "Added. CocoScout sends #{events.empty? ? 'every event' : events.to_sentence} to #{endpoint.url}.", status: :see_other
      else
        redirect_to webhooks_path, alert: endpoint.errors.full_messages.to_sentence, status: :see_other
      end
    end

    # Turn back on (after it was turned off for failing) or off.
    def update
      on = params[:enabled] == "1"
      @endpoint.update!(disabled_at: on ? nil : Time.current, failure_count: on ? 0 : @endpoint.failure_count)
      redirect_to webhooks_path, notice: on ? "Turned on. Webhooks go to #{@endpoint.url} again." : "Turned off.", status: :see_other
    end

    def destroy
      @endpoint.destroy!
      redirect_to webhooks_path, notice: "Removed #{@endpoint.url}.", status: :see_other
    end

    def test
      Webhooks.ping!(@endpoint)
      redirect_to webhooks_path, notice: "Sent a test event to #{@endpoint.url}. It shows below in a moment.", status: :see_other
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

      redirect_to webhooks_path, alert: "Webhooks come with Pro.", status: :see_other
    end

    def set_endpoint
      @endpoint = @organization.webhook_endpoints.find(params[:endpoint_id])
    end

    def webhooks_path
      manage_organization_webhooks_path(@organization)
    end
  end
end
