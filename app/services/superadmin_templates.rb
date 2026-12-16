# frozen_string_literal: true

# The words of the notifications CocoScout's superadmins get about the
# business (SuperadminNotices; Tim, 2026-11-14): a new organization, and an
# organization starting to pay for Pro. Each is a seeded ContentTemplate (the
# PlatformTemplates pattern) and a notification only: the Notifications list
# and a push, never an email. The subject is what the notification says; the
# body is kept for the template's editor and says the same.
class SuperadminTemplates
  TEMPLATES = [
    { key: "superadmin_sales_reply", name: "A lead replied (to their sales rep)", channel: "message",
      subject: "{{sender}} at {{lead_name}} replied",
      body: %(<p>{{sender}} at <strong>{{lead_name}}</strong> replied: {{excerpt}}</p><p><a href="{{lead_url}}">Answer</a></p>),
      variables: [ { "name" => "sender", "description" => "Who replied" }, { "name" => "lead_name", "description" => "The lead" },
                   { "name" => "excerpt", "description" => "The start of what they wrote" }, { "name" => "lead_url", "description" => "The lead in Sales" } ] },
    { key: "superadmin_sales_prime", name: "Write to people you know from the sales inbox (to the sales rep and superadmins)", channel: "message",
      subject: "Today, 5 to 10 emails to people you know should go out from the sales inbox. {{so_far}}",
      body: %(<p>Today, 5 to 10 emails to people you know should go out from the sales inbox, so it is in regular use before the first sales emails on {{first_day}}. {{so_far}}</p><p><a href="{{sales_url}}">Open Sales</a></p>),
      variables: [ { "name" => "so_far", "description" => "How many went out this week and the most that should, or what is still to be set up" },
                   { "name" => "first_day", "description" => "The day the first sales emails start" }, { "name" => "sales_url", "description" => "Superadmin → Sales" } ] },
    { key: "superadmin_sales_week", name: "This week's sales emails (to the sales rep and superadmins)", channel: "message",
      subject: "{{what}}",
      body: %(<p>{{what}}</p><p><a href="{{sales_url}}">Open Sales</a></p>),
      variables: [ { "name" => "what", "description" => "How many can go out this week and who is waiting, or what is still to be done first" },
                   { "name" => "sales_url", "description" => "Superadmin → Sales" } ] },
    { key: "superadmin_venues_look_alike", name: "Venues that might be the same (to superadmins)", channel: "message",
      subject: "{{what}}",
      body: %(<p>{{what}}.</p><p><a href="{{venues_url}}">Compare them</a></p>),
      variables: [ { "name" => "what", "description" => "Which two, or how many pairs" },
                   { "name" => "venues_url", "description" => "Superadmin → Venues" } ] },
    { key: "superadmin_venue_correction", name: "A correction to a venue (to superadmins)", channel: "message",
      subject: "Correction requested for {{venue_name}}: {{note}}",
      body: %(<p>{{sender}} requested a correction to <strong>{{venue_name}}</strong>: {{note}}</p><p><a href="{{venue_url}}">Open the venue</a></p>),
      variables: [ { "name" => "venue_name", "description" => "The venue" }, { "name" => "sender", "description" => "Who requested it" },
                   { "name" => "note", "description" => "What they wrote" }, { "name" => "venue_url", "description" => "The venue in Superadmin" } ] },
    { key: "superadmin_organization_created", name: "New organization (to superadmins)", channel: "message",
      subject: "New organization: {{organization_name}}, made by {{owner_name}}",
      body: %(<p>{{owner_name}} made a new organization on CocoScout: <strong>{{organization_name}}</strong>.</p><p><a href="{{organization_url}}">Open it in Superadmin</a></p>),
      variables: [ { "name" => "organization_name", "description" => "The new organization" },
                   { "name" => "owner_name", "description" => "Who made it: their name, else their email" },
                   { "name" => "organization_url", "description" => "The organization in Superadmin" } ] },
    { key: "superadmin_pro_started", name: "Organization started Pro (to superadmins)", channel: "message",
      subject: "{{organization_name}} started {{plan}}",
      body: %(<p><strong>{{organization_name}}</strong> started paying for CocoScout Pro: {{plan}}.</p><p><a href="{{finances_url}}">Open its finances in Superadmin</a></p>),
      variables: [ { "name" => "organization_name", "description" => "The organization" },
                   { "name" => "plan", "description" => "Which Pro, e.g. Pro, yearly or Pro on the monthly bill" },
                   { "name" => "finances_url", "description" => "The organization's page in Superadmin → Finances" } ] },
    { key: "superadmin_follower_email_block_bought", name: "Email credits bought (to superadmins)", channel: "message",
      subject: "{{organization_name}} bought {{emails}} email credits for Newsletters for {{price}}",
      body: %(<p><strong>{{organization_name}}</strong> bought {{emails}} email credits for Newsletters for {{price}}. {{how}}</p><p><a href="{{email_url}}">Open Email in Superadmin</a></p>),
      variables: [ { "name" => "organization_name", "description" => "The organization" },
                   { "name" => "emails", "description" => "How many email credits were bought" },
                   { "name" => "price", "description" => "What it costs" },
                   { "name" => "how", "description" => "A sentence: paid by card, or on the next bill" },
                   { "name" => "email_url", "description" => "Superadmin → Finances → Email" } ] },
    { key: "superadmin_mail_volume_close", name: "Mail close to the Mailgun plan (to superadmins)", channel: "message",
      subject: "CocoScout has sent {{sent}} of the {{plan}} emails in this month's Mailgun plan",
      body: %(<p>CocoScout has sent {{sent}} emails in {{month}}, {{percent}}% of the {{plan}} its Mailgun plan includes. Mail past the plan still goes out, at Mailgun's price for each extra thousand.</p><p><a href="{{email_url}}">Open Email in Superadmin</a></p>),
      variables: [ { "name" => "sent", "description" => "Emails sent this month" }, { "name" => "plan", "description" => "What the plan includes" },
                   { "name" => "percent", "description" => "Sent as a share of the plan" }, { "name" => "month", "description" => "The month" },
                   { "name" => "email_url", "description" => "Superadmin → Finances → Email" } ] },
    { key: "superadmin_mail_upgrade_near", name: "Time to move up a Mailgun plan (to superadmins)", channel: "message",
      subject: "At this pace CocoScout will send about {{projected}} emails in {{month}}: time to move up a Mailgun plan",
      body: %(<p>At the pace so far, CocoScout will send about {{projected}} emails in {{month}}. Past {{upgrade_at}} a month the next Mailgun plan costs less than paying for the extra on this one.</p><p><a href="{{email_url}}">Open Email in Superadmin</a></p>),
      variables: [ { "name" => "projected", "description" => "Where the month is heading" }, { "name" => "upgrade_at", "description" => "The volume past which the next plan is cheaper" },
                   { "name" => "month", "description" => "The month" }, { "name" => "email_url", "description" => "Superadmin → Finances → Email" } ] },
    { key: "superadmin_follower_limit_close", name: "Newsletters close to the month's limit (to superadmins)", channel: "message",
      subject: "Newsletters have used {{sent}} of the {{limit}} emails they can send in {{month}}",
      body: %(<p>Organizations have sent {{sent}} emails to followers in {{month}}. At {{limit}} no newsletter sends until next month, so raise the limit before then if the Mailgun plan has room.</p><p><a href="{{email_url}}">Open Email in Superadmin</a></p>),
      variables: [ { "name" => "sent", "description" => "Emails to followers this month" }, { "name" => "limit", "description" => "Where sending stops" },
                   { "name" => "month", "description" => "The month" }, { "name" => "email_url", "description" => "Superadmin → Finances → Email" } ] },
    { key: "superadmin_newsletter_waiting", name: "A newsletter is waiting for a look (to superadmins)", channel: "message",
      subject: "{{organization_name}}'s first email to {{count}} people is waiting for a look",
      body: %(<p><strong>{{organization_name}}</strong> pressed send on \u201C{{subject}}\u201D, to {{count}} people. More than 200 of them were added by hand, and it is this organization's first email like that, so it waits until one of us lets it send.</p><p><a href="{{waiting_url}}">Open Newsletters in Superadmin</a></p>),
      variables: [ { "name" => "organization_name", "description" => "The organization" }, { "name" => "subject", "description" => "The email's subject" },
                   { "name" => "count", "description" => "How many people it goes to" }, { "name" => "waiting_url", "description" => "Superadmin → Newsletters" } ] },
    { key: "superadmin_newsletter_still_waiting", name: "A newsletter is still waiting for a look (to superadmins, each morning)", channel: "message",
      subject: "{{what}} still waiting for a look",
      body: %(<p>{{what}} still waiting for a look. The longest wait began on {{since}}, and the organization was told it usually takes one working day.</p><p><a href="{{waiting_url}}">Open Newsletters in Superadmin</a></p>),
      variables: [ { "name" => "what", "description" => "One email by its organization, or how many are waiting, ending in is or are" },
                   { "name" => "since", "description" => "The day the longest wait began" }, { "name" => "waiting_url", "description" => "Superadmin → Newsletters" } ] },
    { key: "superadmin_newsletters_paused", name: "Sending paused for an organization (to superadmins)", channel: "message",
      subject: "Newsletters paused for {{organization_name}}",
      body: %(<p>Sending is paused for <strong>{{organization_name}}</strong>. {{reason}}</p><p><a href="{{waiting_url}}">Open Newsletters in Superadmin</a></p>),
      variables: [ { "name" => "organization_name", "description" => "The organization" }, { "name" => "reason", "description" => "What happened, with its numbers" },
                   { "name" => "waiting_url", "description" => "Superadmin → Newsletters" } ] }
  ].freeze

  def self.ensure!(keys: nil, overwrite: false)
    TEMPLATES.each do |spec|
      next if keys && !keys.include?(spec[:key])

      template = ContentTemplate.find_or_initialize_by(key: spec[:key])
      next if template.persisted? && !overwrite

      template.assign_attributes(name: spec[:name], category: "payments", channel: spec[:channel], template_type: "structured",
                                 active: true, subject: spec[:subject], body: spec[:body], available_variables: spec[:variables])
      template.save!
    end
  end
end
