# frozen_string_literal: true

# Every word CocoScout writes around The Scouting Report (newsletters plan,
# step 5) that isn't the issue itself: the line at the foot of each copy
# saying why the reader got it, the note on a test, the notification that an
# issue is out, and the page that stops it. Seeded as ContentTemplates (the
# FollowerTemplates pattern); variables are escaped by the caller.
class ScoutingReportTemplates
  TEMPLATES = [
    { key: "scouting_report_footer", name: "The Scouting Report: why they got it", channel: "email",
      subject: "Why you got this",
      body: "<p>You get The Scouting Report because you run {{organization_name}} on CocoScout.</p>",
      variables: [ { "name" => "organization_name", "description" => "The reader's organization" } ] },
    { key: "scouting_report_footer_web", name: "The Scouting Report: the foot of an issue on the website", channel: "email",
      subject: "Who gets this",
      body: "<p>The Scouting Report goes to the people who run organizations on CocoScout.</p>",
      variables: [] },
    { key: "scouting_report_test_note", name: "The Scouting Report: the note on a test", channel: "email",
      subject: "Test",
      body: "<p>This is a test of The Scouting Report, “{{subject}}”, written as {{reader}} would get it. Nothing has gone to anyone else.</p>",
      variables: [ { "name" => "subject", "description" => "The issue's subject" },
                   { "name" => "reader", "description" => "Who the test is written for, e.g. the owner of Stars & Garters (Pro)" } ] },
    { key: "scouting_report_out", name: "The Scouting Report: a new issue is out (notification)", channel: "message",
      subject: "The Scouting Report: {{subject}}",
      body: "<p>A new issue of The Scouting Report, CocoScout's news about new features, is out.</p>",
      variables: [ { "name" => "subject", "description" => "The issue's subject" } ] },
    { key: "scouting_report_stop_page", name: "The Scouting Report: the page that stops it", channel: "email",
      subject: "Stop getting The Scouting Report?",
      body: "<p>The Scouting Report is CocoScout's news about new features. Stopping it changes nothing else: your account, your organization's emails, and everything about your shows stay as they are.</p>",
      variables: [] },
    { key: "scouting_report_stopped_page", name: "The Scouting Report: stopped", channel: "email",
      subject: "You won't get The Scouting Report anymore.",
      body: "<p>Nothing else has changed. Every issue stays on cocoscout.com/scouting-report, and you can turn it back on here or in your notification settings.</p>",
      variables: [] },
    { key: "scouting_report_back_on_page", name: "The Scouting Report: turned back on", channel: "email",
      subject: "The Scouting Report is back on.",
      body: "<p>The next issue comes to you.</p>",
      variables: [] }
  ].freeze

  KEYS = TEMPLATES.map { |spec| spec[:key] }.freeze

  def self.ensure!(keys: nil, overwrite: false)
    TEMPLATES.each do |spec|
      next if keys && !keys.include?(spec[:key])

      template = ContentTemplate.find_or_initialize_by(key: spec[:key])
      next if template.persisted? && !overwrite

      template.assign_attributes(name: spec[:name], category: "mailing_lists", channel: spec[:channel], template_type: "structured",
                                 active: true, subject: spec[:subject], body: spec[:body], available_variables: spec[:variables])
      template.save!
    end
  end

  # Renders with every variable escaped.
  def self.render(key, variables = {})
    ContentTemplateService.render(key, variables.transform_values { |value| ERB::Util.html_escape(value.to_s) })
  end
end
