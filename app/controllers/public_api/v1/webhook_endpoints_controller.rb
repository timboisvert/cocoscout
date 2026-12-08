# frozen_string_literal: true

module PublicApi
  module V1
    # Where the organization's servers hear about things (WebhookEndpoint).
    # The secret is shown when the endpoint is made, and on its page in
    # Organization settings → Integrations.
    class WebhookEndpointsController < BaseController
      def index
        paginate(current_organization.webhook_endpoints) { |e| Api::Presenters.webhook_endpoint(e) }
      end

      # POST /v1/webhook_endpoints { url, events, description }
      def create
        endpoint = current_organization.webhook_endpoints.create!(url: body.require(:url), events: Array(body[:events]).map(&:to_s),
                                                                  description: body[:description].to_s.squish.truncate(200).presence,
                                                                  mode: current_key.mode, created_by_user: acting_user)
        render_one Api::Presenters.webhook_endpoint(endpoint, secret: true), status: :created
      end

      def destroy
        endpoint = current_organization.webhook_endpoints.find(params[:id])
        endpoint.destroy!
        render_one({ id: endpoint.id, deleted: true })
      end

      # POST /v1/webhook_endpoints/:id/test: a "ping" event, delivered now.
      def test
        endpoint = current_organization.webhook_endpoints.find(params[:id])
        delivery = Webhooks.ping!(endpoint)
        render_one({ id: endpoint.id, delivery_id: delivery.id, queued: true })
      end
    end
  end
end
