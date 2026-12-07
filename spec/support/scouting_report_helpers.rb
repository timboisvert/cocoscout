# frozen_string_literal: true

# Shared by the specs of The Scouting Report: people who run organizations,
# and an issue written and tested, ready to send.
module ScoutingReportHelpers
  def runner(name, email = nil)
    user = create(:user, **(email ? { email_address: email } : {}))
    create(:person, name: name, email: user.email_address, user: user)
    user
  end

  def issue_blocks
    [
      { "id" => "mast", "type" => "masthead", "issue" => "December 2026" },
      { "id" => "hello", "type" => "text", "html" => "<p>Hi {{first_name}}, here is what is new for {{organization_name}} and {{followers}} followers.</p>", "plan" => "" },
      { "id" => "proonly", "type" => "text", "html" => "<p>Only on Pro: 500 emails each month.</p>", "plan" => "pro" },
      { "id" => "produceronly", "type" => "text", "html" => "<p>Only on Producer: 250 emails to start.</p>", "plan" => "producer" },
      { "id" => "feat", "type" => "feature", "image_id" => nil, "alt" => "", "heading" => "Newsletters are here", "html" => "<p>Write to your audience.</p>",
        "label" => "Open Newsletters", "url" => "", "feature" => "newsletters", "plan" => "" },
      { "id" => "also", "type" => "also_new", "heading" => "Also new", "items" => [ "A ticket page for every organization", "A penny per email" ] },
      { "id" => "out", "type" => "button", "label" => "Read the guide", "url" => "https://guides.example.org/guide", "feature" => "" }
    ]
  end

  def new_issue(subject: "Newsletters are here", targets: {}, blocks: issue_blocks)
    FollowerEmail.create!(kind: "scouting_report", subject: subject, preheader: "What is new this month", blocks: blocks,
                          targets: ScoutingReportAudience.targets_from(targets))
  end

  # An issue that may be sent: CocoScout's address is set and a test of it
  # as it is now has gone.
  def ready_issue(**options)
    ScoutingReport.postal_address = "123 Example St, Chicago, IL 60601"
    new_issue(**options).tap { |email| ScoutingReportSender.test!(email, addresses: [ "tester@example.com" ]) }
  end

  def html_of(mail) = mail.html_part ? mail.html_part.body.decoded : mail.body.decoded
end

RSpec.configure do |config|
  config.include ScoutingReportHelpers, scouting: true
end
