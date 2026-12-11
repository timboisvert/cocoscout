# frozen_string_literal: true

# The words of the stipend notices (Tim, 2026-12-11), seeded as
# ContentTemplates and sent by StipendNotices. Notifications only (fewer
# emails): channel "message".
class StipendTemplates
  TEMPLATES = [
    { key: "stipend_started", name: "Stipend started (staff)",
      subject: "Your stipend from {{organization_name}}: {{title}}",
      push_body: "{{organization_name}} set up your {{title}} stipend: {{terms}}.",
      body: "<p>Hi {{recipient_name}}, {{organization_name}} set up a stipend for you: {{title}}, {{terms}}.</p>{{#work}}<p><strong>The work:</strong> {{work}}</p>{{/work}}<p>Your first payment is {{first_payment}}.</p>{{#report_line}}<p>{{report_line}}</p>{{/report_line}}<p><a href=\"{{my_payments_link}}\">See it on My Payments</a></p>",
      variables: %w[recipient_name organization_name title terms work first_payment report_line my_payments_link] },
    { key: "stipend_report_requested", name: "Stipend report requested (staff)",
      subject: "Your {{period}} report for {{organization_name}}",
      push_body: "Send {{organization_name}} your {{period}} report for your {{title}} stipend.",
      body: "<p>Hi {{recipient_name}}, {{organization_name}} requests a short report of what you did in {{period}} for your {{title}} stipend.</p><p>{{pay_line}}</p><p><a href=\"{{report_link}}\">Send the report</a></p>",
      variables: %w[recipient_name organization_name title period pay_line report_link] },
    { key: "stipend_report_reminder", name: "Stipend report reminder (staff)",
      subject: "A reminder: your {{period}} report for {{organization_name}}",
      push_body: "A reminder: your {{period}} report for your {{title}} stipend hasn't been sent yet.",
      body: "<p>Hi {{recipient_name}}, this is a reminder that {{organization_name}} is still waiting on your {{period}} report for your {{title}} stipend.</p><p>{{pay_line}}</p><p><a href=\"{{report_link}}\">Send the report</a></p>",
      variables: %w[recipient_name organization_name title period pay_line report_link] },
    { key: "stipend_report_sent", name: "Stipend report sent (managers)",
      subject: "{{person_name}} sent the {{period}} report",
      push_body: "{{person_name}} sent the {{period}} report for the {{title}} stipend. It is waiting on your approval.",
      body: "<p>{{person_name}} sent the {{period}} report for the {{title}} stipend ({{amount}}):</p><blockquote>{{report}}</blockquote><p>The payment joins the payout run once it is approved.</p><p><a href=\"{{stipend_link}}\">Approve it or send it back</a></p>",
      variables: %w[person_name title period amount report stipend_link] },
    { key: "stipend_report_returned", name: "Stipend report sent back (staff)",
      subject: "{{organization_name}} sent back your {{period}} report",
      push_body: "{{organization_name}} sent back your {{period}} report for your {{title}} stipend.",
      body: "<p>Hi {{recipient_name}}, {{organization_name}} sent back your {{period}} report for your {{title}} stipend.</p>{{#return_note}}<p><strong>Their note:</strong> {{return_note}}</p>{{/return_note}}<p><a href=\"{{report_link}}\">Change it and send it again</a></p>",
      variables: %w[recipient_name organization_name title period return_note report_link] },
    { key: "stipend_payments_on_run", name: "Stipends on the payout run (managers)",
      subject: "{{count_words}} on the payout run",
      push_body: "{{count_words}} joined the payout run: {{names}}, {{total}}.",
      body: "<p>{{count_words}} joined the payout run for {{payday}}: {{names}}, {{total}} in all.</p><p>They are paid when the run is submitted.</p><p><a href=\"{{payout_run_url}}\">Open the payout run</a></p>",
      variables: %w[count_words names total payday payout_run_url] }
  ].freeze

  def self.keys = TEMPLATES.map { |t| t[:key] }

  def self.ensure!(keys: nil, overwrite: false)
    TEMPLATES.each do |spec|
      next if keys && !keys.include?(spec[:key])

      template = ContentTemplate.find_or_initialize_by(key: spec[:key])
      next if template.persisted? && !overwrite

      template.assign_attributes(name: spec[:name], category: "shows", channel: "message", template_type: "structured",
                                 active: true, subject: spec[:subject], body: spec[:body],
                                 available_variables: spec[:variables].map { |name| { "name" => name, "description" => name.humanize } })
      template.push_body = spec[:push_body]
      template.save!
    end
  end
end
