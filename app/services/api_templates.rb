# frozen_string_literal: true

# The words of the API's notices (plan: ~/.claude/plans/cocoscout-api.md).
# Seeded ContentTemplates, like BooksTemplates; each is a notification only
# (the Notifications list and a push), never an email.
class ApiTemplates
  TEMPLATES = [
    # To whoever made the webhook: it failed too many times and was turned off.
    { key: "api_webhook_disabled", name: "A webhook was turned off", channel: "message",
      subject: "Webhooks to {{endpoint_host}} were turned off",
      body: %(<p>Hi {{recipient_name}},</p><p>CocoScout couldn't deliver {{organization_name}}'s webhooks to <strong>{{endpoint_url}}</strong> {{failures}} times in a row, so it stopped sending them there. Nothing else changed: sales, check-ins, and your API keys work as before.</p><p>When that server is working again, turn the webhook back on from <a href="{{integrations_url}}">Organization settings → Integrations</a>.</p>),
      variables: [ { "name" => "recipient_name", "description" => "Who the notice is to" },
                   { "name" => "organization_name", "description" => "The organization" },
                   { "name" => "endpoint_url", "description" => "Where the webhooks were going" },
                   { "name" => "endpoint_host", "description" => "That address's host, e.g. example.com" },
                   { "name" => "failures", "description" => "How many failed in a row" },
                   { "name" => "integrations_url", "description" => "Organization settings → Integrations" } ] }
  ].freeze

  def self.ensure!(keys: nil, overwrite: false)
    TEMPLATES.each do |spec|
      next if keys && !keys.include?(spec[:key])

      template = ContentTemplate.find_or_initialize_by(key: spec[:key])
      next if template.persisted? && !overwrite

      template.assign_attributes(name: spec[:name], category: "general", channel: spec[:channel], template_type: "structured",
                                 active: true, subject: spec[:subject], body: spec[:body], available_variables: spec[:variables])
      template.save!
    end
  end
end
