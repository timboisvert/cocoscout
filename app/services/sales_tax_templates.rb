# frozen_string_literal: true

# The words of the two notices about a sales tax return coming due
# (SalesTaxReturnNotices; Tim, 2026-11-28). Each is a seeded ContentTemplate
# and a notification only, never an email: the Notifications list and a
# push. The subject is what the notification says; the body is kept for the
# template's editor and says the same.
class SalesTaxTemplates
  VARIABLES = [
    { "name" => "organization_name", "description" => "The organization" },
    { "name" => "tax_name", "description" => "The tax's name on receipts, e.g. Sales tax" },
    { "name" => "period", "description" => "The period the return covers, e.g. October 2026" },
    { "name" => "due_date", "description" => "When the return is due, e.g. Friday, November 20" },
    { "name" => "amount", "description" => "What the return stands at today, e.g. $533.66" },
    { "name" => "agency_name", "description" => "Who the organization said it pays this tax to" },
    { "name" => "return_url", "description" => "The return's walk-through on the Sales tax page" }
  ].freeze

  TEMPLATES = [
    { key: "sales_tax_return_due_soon", name: "Sales tax: a return is coming due (to the organization's managers)",
      subject: "{{tax_name}} for {{period}} is due {{due_date}}: {{amount}} to {{agency_name}}",
      body: %(<p>{{organization_name}}'s {{tax_name}} return for {{period}} is due {{due_date}}, by the schedule entered on the Sales tax page. ) +
            %(It stands at {{amount}} today, paid to {{agency_name}}, and it isn't marked paid.</p>) +
            %(<p><a href="{{return_url}}">File and pay this return</a></p>) },
    { key: "sales_tax_return_due_today", name: "Sales tax: a return is due today (to the organization's managers)",
      subject: "{{tax_name}} for {{period}} is due today: {{amount}} to {{agency_name}}",
      body: %(<p>{{organization_name}}'s {{tax_name}} return for {{period}} is due today, {{due_date}}, by the schedule entered on the Sales tax page. ) +
            %(It stands at {{amount}}, paid to {{agency_name}}, and it isn't marked paid.</p>) +
            %(<p><a href="{{return_url}}">File and pay this return</a></p>) }
  ].freeze

  def self.ensure!(keys: nil, overwrite: false)
    TEMPLATES.each do |spec|
      next if keys && !keys.include?(spec[:key])

      template = ContentTemplate.find_or_initialize_by(key: spec[:key])
      next if template.persisted? && !overwrite

      template.assign_attributes(name: spec[:name], category: "ticketing", channel: "message", template_type: "structured",
                                 active: true, subject: spec[:subject], body: spec[:body], available_variables: VARIABLES)
      template.save!
    end
  end
end
