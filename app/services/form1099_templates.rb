# frozen_string_literal: true

# The words of the three notices about last year's 1099s, to an organization's
# owner and managers (Form1099Notices; Tim, 2026-12-28). Each is a seeded
# ContentTemplate and a notification only, never an email. The subject is what
# the notification says; the body is kept for the template's editor.
class Form1099Templates
  VARIABLES = [
    { "name" => "organization_name", "description" => "The organization" },
    { "name" => "tax_year", "description" => "The year the 1099s are for, e.g. 2026" },
    { "name" => "who_needs", "description" => "Who has no 1099 yet, e.g. 10 people need a 2026 1099" },
    { "name" => "still_to_do", "description" => "What is left, e.g. 4 to review and 3 to send" },
    { "name" => "due_date", "description" => "When they are due, e.g. Monday, February 1" },
    { "name" => "list_url", "description" => "The 1099s and W-9s page for the year" }
  ].freeze

  LINK = %(<p><a href="{{list_url}}">Open 1099s and W-9s</a></p>)

  TEMPLATES = [
    { key: "forms_1099_to_create", name: "1099s: it is time to create them (to the organization's managers)",
      subject: "{{who_needs}}. Each one is due to the person and to the IRS by {{due_date}}",
      body: %(<p>{{who_needs}} from {{organization_name}}. The year's last payments are in, so the 1099s can be created and reviewed. ) +
            %(Each person's copy and the IRS filing are due {{due_date}}.</p>) + LINK },
    { key: "forms_1099_due_soon", name: "1099s: they are due in a week (to the organization's managers)",
      subject: "{{tax_year}} 1099s are due {{due_date}}. Still to do in CocoScout: {{still_to_do}}",
      body: %(<p>{{organization_name}}'s {{tax_year}} 1099s are due to each person and to the IRS by {{due_date}}. Still to do in CocoScout: {{still_to_do}}.</p>) + LINK },
    { key: "forms_1099_due_today", name: "1099s: they are due today (to the organization's managers)",
      subject: "{{tax_year}} 1099s are due today. Still to do in CocoScout: {{still_to_do}}",
      body: %(<p>{{organization_name}}'s {{tax_year}} 1099s are due to each person and to the IRS today, {{due_date}}. Still to do in CocoScout: {{still_to_do}}.</p>) + LINK }
  ].freeze

  def self.ensure!(keys: nil, overwrite: false)
    TEMPLATES.each do |spec|
      next if keys && !keys.include?(spec[:key])

      template = ContentTemplate.find_or_initialize_by(key: spec[:key])
      next if template.persisted? && !overwrite

      template.assign_attributes(name: spec[:name], category: "payments", channel: "message", template_type: "structured",
                                 active: true, subject: spec[:subject], body: spec[:body], available_variables: VARIABLES)
      template.save!
    end
  end
end
