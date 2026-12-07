# frozen_string_literal: true

# The words around website forms (Tim, 2026-12-07): the email each
# submission is forwarded in, and the page someone sees after sending a form
# that doesn't say where to go next. Seeded as ContentTemplates (the
# PlatformTemplates pattern).
class WebsiteFormTemplates
  TEMPLATES = [
    # Each submission, to the addresses on the form (WebsiteFormSubmissionJob).
    # Replies go to the person who filled it in, when they gave an email.
    { key: "website_form_submission", name: "Website form: a submission", channel: "email",
      subject: "{{subject}}",
      body: %(<p>Someone filled in {{form_name}} on {{organization_name}}'s website.</p>{{fields}}{{#reply_to}}<p>Reply to this email to answer {{reply_to}}.</p>{{/reply_to}}<p><a href="{{form_url}}">See every submission on CocoScout</a></p>),
      variables: [ { "name" => "subject", "description" => "The form's own subject line (its _subject field), else the form's name" },
                   { "name" => "form_name", "description" => "The form's name in CocoScout, e.g. Booking form" },
                   { "name" => "organization_name", "description" => "The organization" },
                   { "name" => "fields", "description" => "Every field the form sent, as a table of names and answers" },
                   { "name" => "reply_to", "description" => "The email address of the person who filled it in, when they gave one" },
                   { "name" => "form_url", "description" => "The form's page in CocoScout" } ] },
    # The page after sending a form that has no _next address.
    { key: "website_form_thanks_page", name: "Website form: thank-you page", channel: "email",
      subject: "Thanks, we have it",
      body: %(<p>{{organization_name}} has your message and will be in touch.</p>),
      variables: [ { "name" => "organization_name", "description" => "The organization the form belongs to" } ] }
  ].freeze

  def self.ensure!(keys: nil, overwrite: false)
    TEMPLATES.each do |spec|
      next if keys && !keys.include?(spec[:key])

      template = ContentTemplate.find_or_initialize_by(key: spec[:key])
      next if template.persisted? && !overwrite

      template.assign_attributes(name: spec[:name], category: "website_forms", channel: spec[:channel], template_type: "structured",
                                 active: true, subject: spec[:subject], body: spec[:body], available_variables: spec[:variables])
      template.save!
    end
  end
end
