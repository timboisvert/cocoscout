# frozen_string_literal: true

# A webhook turned off after failing too many times (WebhookDeliveryJob):
# whoever made it hears, or the owner when that person can no longer manage
# the organization. The words are ApiTemplates. A notice that can't be sent
# is logged and never fails the delivery job.
class WebhookEndpointNotices
  class << self
    def disabled(endpoint)
      organization = endpoint.organization
      user = [ endpoint.created_by_user, organization.owner ].compact.find { |u| organization.manageable_by?(u) }
      return unless user

      Notifier.deliver(
        user: user, category: "integrations", kind: "api_webhook_disabled", template_key: "api_webhook_disabled",
        variables: { recipient_name: (user.person&.name.presence || "there"), organization_name: organization.name,
                     endpoint_url: endpoint.url, endpoint_host: (URI.parse(endpoint.url).host rescue endpoint.url),
                     failures: endpoint.failure_count.to_s,
                     integrations_url: urls.section_manage_organization_url(organization, section: "integrations", **url_options) },
        path: urls.section_manage_organization_path(organization, section: "integrations"), organization: organization, subject: endpoint
      )
    rescue StandardError => e
      Rails.logger.error("[WebhookEndpointNotices] endpoint #{endpoint.id} disabled, notice not sent: #{e.class}: #{e.message}")
    end

    private

    def urls = Rails.application.routes.url_helpers

    def url_options = Rails.application.config.action_mailer.default_url_options || {}
  end
end
