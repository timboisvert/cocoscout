# frozen_string_literal: true

# Every word CocoScout writes around mailing lists (V1.1): the line at the
# bottom of each email to followers, the unsubscribe page, the starter draft
# for announcing a show, the note on a test send, the email telling someone a
# list was shared with them, and the one carrying an export. The manager's own
# emails are their own words. Seeded as ContentTemplates (the PlatformTemplates
# pattern); variables are escaped by the caller.
class FollowerTemplates
  CONTRACT_LIST_VARIABLES = [
    { "name" => "organization_name", "description" => "The organization that sells the tickets" },
    { "name" => "organization_possessive", "description" => "e.g. Stars & Garters'" },
    { "name" => "contractor_name", "description" => "The contractor, by its own organization's name when it has one" },
    { "name" => "contractor_possessive", "description" => "e.g. The Holly Problem's" },
    { "name" => "box_words", "description" => "What the box says at checkout" },
    { "name" => "production_name", "description" => "The production, when the notice is about one" },
    { "name" => "follower_count", "description" => "e.g. 100" },
    { "name" => "changer_name", "description" => "The organization whose person changed the text" }
  ].freeze

  PAGE_FOLLOW_VARIABLES = [
    { "name" => "organization_name", "description" => "The organization whose ticket page it is" },
    { "name" => "organization_possessive", "description" => "e.g. The Holly Problem's" },
    { "name" => "email", "description" => "The address entered" },
    { "name" => "confirm_url", "description" => "The link that confirms it (the email only)" },
    { "name" => "page_url", "description" => "The ticket page" }
  ].freeze

  TEMPLATES = [
    { key: "follower_email_footer", name: "Follower email: why they got it", channel: "email",
      subject: "Why you got this",
      body: "<p>You're getting this because you signed up to hear from {{organization_name}}.</p>",
      variables: [ { "name" => "organization_name", "description" => "The organization sending it" } ] },
    { key: "follower_email_footer_checkout", name: "Follower email: why they got it (followed when buying tickets)", channel: "email",
      subject: "Why you got this",
      body: "<p>You get this because you chose to follow {{organization_name}} when you bought tickets.</p>",
      variables: [ { "name" => "organization_name", "description" => "The organization sending it" } ] },
    { key: "follower_email_footer_shared", name: "Follower email: why they got it (followed at another organization's checkout or sign-up page)", channel: "email",
      subject: "Why you got this",
      body: "<p>You get this because you chose to follow {{organization_name}} at {{seller_name}}.</p>",
      variables: [ { "name" => "organization_name", "description" => "The organization sending it" },
                   { "name" => "seller_name", "description" => "The organization whose checkout or sign-up page had the box" } ] },
    { key: "follower_email_footer_course", name: "Follower email: why they got it (followed when signing up for a course)", channel: "email",
      subject: "Why you got this",
      body: "<p>You get this because you chose to follow {{organization_name}} when you signed up for a course.</p>",
      variables: [ { "name" => "organization_name", "description" => "The organization sending it" } ] },
    { key: "follower_email_footer_page", name: "Follower email: why they got it (followed from the ticket page)", channel: "email",
      subject: "Why you got this",
      body: "<p>You get this because you followed {{organization_name}} from its ticket page.</p>",
      variables: [ { "name" => "organization_name", "description" => "The organization sending it" } ] },
    { key: "follower_email_footer_added", name: "Follower email: why they got it (added by the organization)", channel: "email",
      subject: "Why you got this",
      body: "<p>You get this because {{organization_name}} added you to its mailing list.</p>",
      variables: [ { "name" => "organization_name", "description" => "The organization sending it" } ] },
    { key: "follower_email_test_note", name: "Follower email: test send note", channel: "email",
      subject: "[Test] {{subject}}",
      body: "<p>This is a test of an email to your followers. They'll get it without this line, with their own first name.</p>",
      variables: [ { "name" => "subject", "description" => "The email's subject" } ] },
    { key: "follower_email_announce", name: "Follower email: announce a show", channel: "email",
      subject: "{{show_title}}: {{show_date}}",
      body: "<p>Hi {{first_name}},</p><p>{{show_title}} is {{show_date}} at {{show_time}}. We'd love to see you there.</p><p>See you soon,<br>{{organization_name}}</p>",
      variables: [ { "name" => "first_name", "description" => "Kept as is: filled in per follower when it's sent" },
                   { "name" => "show_title", "description" => "The show's title" },
                   { "name" => "show_date", "description" => "e.g. Friday, November 7" },
                   { "name" => "show_time", "description" => "e.g. 8:00 PM" },
                   { "name" => "organization_name", "description" => "The organization sending it" } ] },
    { key: "follower_unsubscribed_page", name: "Follower unsubscribe page", channel: "email",
      subject: "You're unsubscribed",
      body: "<p>You won't get emails from {{organization_name}} anymore. Your tickets and receipts still come as usual.</p>",
      variables: [ { "name" => "organization_name", "description" => "The organization they left" } ] },
    { key: "follower_resubscribed_page", name: "Follower resubscribe page", channel: "email",
      subject: "You're back on the list",
      body: "<p>{{organization_name}} will email you again. You can unsubscribe from any of their emails.</p>",
      variables: [ { "name" => "organization_name", "description" => "The organization they rejoined" } ] },
    { key: "followers_export_ready", name: "Followers export ready", channel: "email",
      subject: "Your followers, as a spreadsheet",
      body: "<p>Hi {{first_name}},</p><p>Here's {{what}}: {{follower_count}}, with where each came from. The spreadsheet is attached.</p>",
      variables: [ { "name" => "first_name", "description" => "Their first name" },
                   { "name" => "what", "description" => "e.g. everyone in My Followers, or Dan Feltey's shows" },
                   { "name" => "follower_count", "description" => "e.g. 1,046 followers" } ] },
    # A contract's mailing list (ContractMailingLists; Newsletters, step 1):
    # notifications, never emails. The subject is the notification's line.
    { key: "mailing_list_offered", name: "A contractor's mailing list is offered at checkout (to the contractor's side)", channel: "message",
      subject: "{{organization_name}} now offers your mailing list when it sells your tickets.",
      body: %(<p>Buyers can tick "{{box_words}}". You can see the box, change its text, or switch it off in Newsletters.</p>),
      variables: CONTRACT_LIST_VARIABLES },
    # The same, when the box's first place is a course's sign-up page.
    { key: "mailing_list_offered_course", name: "A contractor's mailing list is offered on a course's sign-up page (to the contractor's side)", channel: "message",
      subject: "{{organization_name}} now offers your mailing list when people register for {{production_name}}.",
      body: %(<p>People who register can tick "{{box_words}}". You can see the box, change its text, or switch it off in Newsletters.</p>),
      variables: CONTRACT_LIST_VARIABLES },
    { key: "mailing_list_first_follower", name: "A contractor's list has its first follower (to the contractor's side)", channel: "message",
      subject: "{{contractor_name}} has a first follower through {{organization_name}}.",
      body: "<p>Someone was added to {{contractor_possessive}} mailing list at {{organization_name}}.</p>",
      variables: CONTRACT_LIST_VARIABLES },
    { key: "mailing_list_milestone", name: "A contractor's list reached a milestone (to the contractor's side)", channel: "message",
      subject: "{{follower_count}} people follow {{contractor_name}} through {{organization_name}}.{{cost_line}}",
      body: "<p>{{follower_count}} people are on {{contractor_possessive}} mailing list at {{organization_name}}.{{cost_line}}</p>",
      variables: CONTRACT_LIST_VARIABLES + [ { "name" => "cost_line", "description" => "For a contractor with an organization: what an email to all of them costs, e.g. \" Telling them about your next date costs $1.00.\" Empty otherwise." } ] },
    { key: "mailing_list_words_changed", name: "The text on a contractor's checkout box changed (to the other side)", channel: "message",
      subject: %({{changer_name}} changed the text on {{contractor_possessive}} box at {{organization_possessive}} checkout. It now says "{{box_words}}".),
      body: %(<p>The box for {{contractor_possessive}} mailing list at {{organization_possessive}} checkout now says "{{box_words}}".</p>),
      variables: CONTRACT_LIST_VARIABLES },
    { key: "mailing_list_contractor_off", name: "A contractor stopped offering its mailing list (to the organization selling)", channel: "message",
      subject: "{{contractor_name}} stopped offering its mailing list at your checkout. Nothing else changed.",
      body: "<p>The box for {{contractor_possessive}} mailing list is off your checkout. The people already on the list stay on it.</p>",
      variables: CONTRACT_LIST_VARIABLES },
    { key: "mailing_list_contractor_on", name: "A contractor is offering its mailing list again (to the organization selling)", channel: "message",
      subject: "{{contractor_name}} is offering its mailing list at your checkout again.",
      body: "<p>The box for {{contractor_possessive}} mailing list is back on your checkout.</p>",
      variables: CONTRACT_LIST_VARIABLES },
    { key: "mailing_list_seller_off", name: "An organization stopped offering a contractor's mailing list (to the contractor's side)", channel: "message",
      subject: "{{organization_name}} stopped offering your mailing list at its checkout for {{production_name}}. Your followers stay.",
      body: "<p>The box for {{contractor_possessive}} mailing list is off {{organization_possessive}} checkout for {{production_name}}.</p>",
      variables: CONTRACT_LIST_VARIABLES },
    { key: "mailing_list_seller_on", name: "An organization is offering a contractor's mailing list again (to the contractor's side)", channel: "message",
      subject: "{{organization_name}} is offering your mailing list at its checkout for {{production_name}} again.",
      body: "<p>The box for {{contractor_possessive}} mailing list is back on {{organization_possessive}} checkout for {{production_name}}.</p>",
      variables: CONTRACT_LIST_VARIABLES },
    # Following from a ticket page (TicketPageFollow; Newsletters, step 2):
    # one email to confirm the address, and the two messages the page shows.
    { key: "ticket_page_follow_confirm", name: "Ticket page: confirm that you want to follow", channel: "email",
      subject: "Confirm that you want news from {{organization_name}}",
      body: %(<p>Someone entered this address on {{organization_possessive}} ticket page. If that was you, confirm it here.</p><p><a href="{{confirm_url}}">Yes, follow {{organization_name}}</a></p><p>If it wasn't you, do nothing. You won't be added, and you won't hear from us again.</p>),
      variables: PAGE_FOLLOW_VARIABLES },
    { key: "ticket_page_follow_already", name: "Ticket page: the address already follows", channel: "email",
      subject: "You already follow {{organization_name}}",
      body: %(<p>Someone entered this address on {{organization_possessive}} ticket page. You already follow {{organization_name}}, so there is nothing to do.</p><p><a href="{{page_url}}">See what's on</a></p><p>Every email from {{organization_name}} has a one-click way to stop.</p>),
      variables: PAGE_FOLLOW_VARIABLES },
    { key: "ticket_page_follow_sent", name: "Ticket page: check your email (on the page)", channel: "email",
      subject: "Check your email",
      body: "<p>We sent a link to {{email}}. Click it to start following {{organization_name}}.</p>",
      variables: PAGE_FOLLOW_VARIABLES },
    { key: "ticket_page_follow_done", name: "Ticket page: you're following (on the page)", channel: "email",
      subject: "You're following {{organization_name}}",
      body: "<p>You'll hear about new dates and news. Every email has a one-click way to stop.</p>",
      variables: PAGE_FOLLOW_VARIABLES },
    # The pass for contracts that were already live (NewslettersPass): one
    # notification to each contractor's organization.
    # Newsletters, step 3: the guards (NewsletterGuards). To the organization's owner and managers.
    { key: "newsletter_let_through_sent", name: "Newsletters: CocoScout looked at an email that was waiting, and it is sending", channel: "message",
      subject: "CocoScout looked at \u201C{{subject}}\u201D, and it is sending to {{count}}.",
      body: "<p>Your later emails won't wait for a look.</p>",
      variables: [ { "name" => "organization_name", "description" => "The organization" }, { "name" => "subject", "description" => "The email's subject" },
                   { "name" => "count", "description" => "e.g. 612 people" } ] },
    { key: "newsletter_let_through", name: "Newsletters: CocoScout looked at an email that was waiting, and it is ready to send", channel: "message",
      subject: "CocoScout looked at \u201C{{subject}}\u201D. It is ready for you to send.",
      body: "<p>It didn't send by itself: {{reason}}</p><p>It is in your drafts, and it won't wait for a look again.</p>",
      variables: [ { "name" => "organization_name", "description" => "The organization" }, { "name" => "subject", "description" => "The email's subject" },
                   { "name" => "reason", "description" => "Why it didn't send by itself" } ] },
    { key: "newsletter_sent_back", name: "Newsletters: CocoScout sent a waiting email back", channel: "message",
      subject: "CocoScout sent \u201C{{subject}}\u201D back to your drafts.",
      body: "<p>{{note}}</p><p>Nothing was sent, and no emails were used.</p>",
      variables: [ { "name" => "organization_name", "description" => "The organization" }, { "name" => "subject", "description" => "The email's subject" },
                   { "name" => "note", "description" => "The superadmin's note" } ] },
    { key: "newsletter_sending_paused", name: "Newsletters: sending is paused for an organization", channel: "message",
      subject: "Sending is paused for {{organization_name}}.",
      body: "<p>{{reason}}</p><p>CocoScout is looking, and will write to you. Your followers and your emails are untouched.</p>",
      variables: [ { "name" => "organization_name", "description" => "The organization" }, { "name" => "reason", "description" => "What happened, with its numbers" } ] },
    { key: "newsletter_sending_resumed", name: "Newsletters: sending is switched back on for an organization", channel: "message",
      subject: "{{organization_name}} can send newsletters again.",
      body: "<p>CocoScout looked, and sending is switched back on.</p>",
      variables: [ { "name" => "organization_name", "description" => "The organization" } ] },
    { key: "ticket_page_ready", name: "An organization has a ticket page for its dates under contract (the pass)", channel: "message",
      subject: "{{organization_name}} now has a ticket page, {{page_address}}, with {{what}} you have under contract.{{also}}",
      body: "<p>Put the address in your profile and on your posters. Each button opens the page of the organization that sells the tickets or takes the registrations.</p>",
      variables: [ { "name" => "organization_name", "description" => "The contractor's own organization" },
                   { "name" => "page_address", "description" => "e.g. cocoscout.com/tickets/the-holly-problem" },
                   { "name" => "what", "description" => "every date, every course, or every date and course" },
                   { "name" => "also", "description" => "A sentence about its mailing list at checkout or at sign-up, or nothing" } ] }
  ].freeze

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
