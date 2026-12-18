# frozen_string_literal: true

# The words of a request for availability and its reminder (Tim,
# 2026-12-18). Each is a seeded ContentTemplate, sent as a notification and
# an email.
class AvailabilityRequestTemplates
  VARS = [
    { "name" => "recipient_name", "description" => "The person's first name" },
    { "name" => "organization_name", "description" => "The organization" },
    { "name" => "production_name", "description" => "The production" },
    { "name" => "dates", "description" => "The dates the request is for" },
    { "name" => "reply_by", "description" => "The date to answer by" },
    { "name" => "note", "description" => "A note from the production team, when there is one" },
    { "name" => "answer_url", "description" => "Where the person answers" }
  ].freeze

  TEMPLATES = [
    { key: "availability_requested", name: "Availability requested (to performers)", category: "casting", channel: "both",
      subject: "[{{production_name}}] Can you make these dates?",
      push_body: "{{organization_name}} requested your availability for {{production_name}} by {{reply_by}}.",
      body: %(<p>Hi {{recipient_name}},</p><p>{{organization_name}} is casting <strong>{{production_name}}</strong> and would like to know which of these dates you can make:</p>{{dates}}{{#note}}<p>{{note}}</p>{{/note}}<p>Please answer by {{reply_by}}.</p><p><a href="{{answer_url}}">Answer for each date</a></p>),
      variables: VARS },
    { key: "availability_reminder", name: "Availability reminder (to performers who have not answered)", category: "casting", channel: "both",
      subject: "[{{production_name}}] A reminder: can you make these dates?",
      push_body: "{{organization_name}} is still waiting for your availability for {{production_name}}.",
      body: %(<p>Hi {{recipient_name}},</p><p>{{organization_name}} is still waiting to hear which of these dates for <strong>{{production_name}}</strong> you can make:</p>{{dates}}<p>Please answer by {{reply_by}}.</p><p><a href="{{answer_url}}">Answer for each date</a></p>),
      variables: VARS }
  ].freeze

  def self.ensure!(keys: nil, overwrite: false)
    TEMPLATES.each do |spec|
      next if keys && !keys.include?(spec[:key])

      template = ContentTemplate.find_or_initialize_by(key: spec[:key])
      next if template.persisted? && !overwrite

      template.assign_attributes(name: spec[:name], category: spec[:category], channel: spec[:channel], template_type: "structured",
                                 active: true, subject: spec[:subject], body: spec[:body], available_variables: spec[:variables])
      template.push_body = spec[:push_body] if spec[:push_body] && template.has_attribute?(:push_body)
      template.save!
    end
  end
end
