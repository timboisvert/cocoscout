# frozen_string_literal: true

# The words of every Ticketing email, in one place: what buyers get (their
# tickets, a reminder, a change, a move, a refund, a cancellation), what the
# theater gets (TicketingNotifier's notices), and the invitations. They're
# seeded as ContentTemplates — the superadmin can edit them — and rendered
# through ContentTemplateService, never hardcoded in a mailer.
#
# Bodies are one line each: ContentTemplate#format_html turns a newline
# into <br>. Blocks that are data, not words — a show's when-and-where, the
# tickets' QR codes, a sales table — are built by the mailer or arrive as
# ready-made HTML in a variable.
class TicketingTemplates
  FOOTER = %(<p style="color:#6b7280;font-size:12px;margin-top:20px">You get these because {{organization_name}} chose you in Ticketing settings. <a href="{{settings_url}}">Change what you get</a></p>)
  SHOW_VARS = [
    { "name" => "show_title", "description" => "The show's title" },
    { "name" => "show_date", "description" => "Day and date, e.g. Friday, October 10" },
    { "name" => "show_time", "description" => "Start time, e.g. 7:30 PM" },
    { "name" => "show_url", "description" => "The show's page in Ticketing" }
  ].freeze
  BUYER_VARS = [
    { "name" => "first_name", "description" => "Buyer's first name" },
    { "name" => "organization_name", "description" => "The theater selling the tickets" },
    { "name" => "show_title", "description" => "The show's title" },
    { "name" => "show_date", "description" => "Day and date, e.g. Friday, October 10" },
    { "name" => "show_time", "description" => "Start time, e.g. 7:30 PM" },
    { "name" => "venue", "description" => "Venue and room" },
    { "name" => "ticket_count", "description" => "e.g. 2 tickets" },
    { "name" => "ticket_count_verb", "description" => "is or are, to match ticket_count" },
    { "name" => "order_code", "description" => "The order's short code" },
    { "name" => "order_url", "description" => "Link to the buyer's tickets" }
  ].freeze

  # Set when the organization attaches PDF tickets (attach_pdf_tickets);
  # blank otherwise, so the line about the PDF only shows when it's there.
  PDF_VAR = { "name" => "pdf_attached", "description" => "Set when the tickets are attached as a PDF (blank otherwise)" }.freeze

  # Where a refund went: back to the card, back onto a gift certificate, or both.
  REFUND_WHERE_VAR = { "name" => "refund_where", "description" => "Where the money goes back to: the card, a gift certificate, or both, with how long it takes" }.freeze

  def self.v(*names)
    names.map { |n| n.is_a?(Hash) ? n : { "name" => n.to_s, "description" => n.to_s.humanize } }
  end

  TEMPLATES = [
    # --- Buyers. The mailer adds the when-and-where block, the tickets (one
    # QR each), any products, and the order link under these words.
    { key: "ticket_order_confirmation", name: "Ticket Order Confirmation", channel: "email",
      subject: "Your tickets for {{show_title}}",
      body: %(<p>Hi {{first_name}},</p><p>You're going to <strong>{{show_title}}</strong> at {{organization_name}}. Here {{ticket_count_verb}} your {{ticket_count}}: show the codes below at the door, on your phone or printed.</p>{{#pdf_attached}}<p>They're attached as a PDF too, one page per ticket, if you'd like to print them.</p>{{/pdf_attached}}{{#refund_policy}}<p><strong>Refund policy:</strong> {{refund_policy}}</p>{{/refund_policy}}),
      variables: BUYER_VARS + v({ "name" => "refund_policy", "description" => "The refund policy they bought under, in full (blank for comps and free tickets)" },
                                PDF_VAR) },
    { key: "ticket_purchase_confirmation", name: "Ticket Purchase Confirmation (several shows)", channel: "email",
      subject: "Your tickets for {{what}}",
      body: %(<p>Hi {{first_name}},</p><p>You're going to {{show_count}} at {{organization_name}}{{#pass_name}} with your {{pass_name}}{{/pass_name}}: {{show_list}}. Each show's tickets are below: show the codes at the door, on your phone or printed.</p>{{#pdf_attached}}<p>They're attached as a PDF too, one page per ticket, if you'd like to print them.</p>{{/pdf_attached}}{{#refund_policy}}<p><strong>Refund policy:</strong> {{refund_policy}}</p>{{/refund_policy}}),
      variables: v({ "name" => "first_name", "description" => "Buyer's first name" },
                   { "name" => "organization_name", "description" => "The theater selling the tickets" },
                   { "name" => "what", "description" => "The pass's name, or the shows' titles" },
                   { "name" => "show_count", "description" => "e.g. 2 shows" },
                   { "name" => "show_list", "description" => "Each show with its date, e.g. Breaking Dawn Part 1 (Fri, Oct 10) and Part 2 (Sat, Oct 11)" },
                   { "name" => "pass_name", "description" => "The pass, when they bought one (blank otherwise)" },
                   { "name" => "refund_policy", "description" => "The refund policy they bought under; each show's when they differ" },
                   PDF_VAR) },
    { key: "ticket_pass_bought", name: "Credit pass bought", channel: "email",
      subject: "Your {{pass_name}}",
      body: %(<p>Hi {{first_name}},</p><p>Your {{pass_name}} from {{organization_name}} is ready: {{credits_words}} for {{covers}}, to use by {{ends_on}}. Pick your shows on your pass's page below whenever you like; each credit becomes a ticket.</p>),
      variables: v({ "name" => "first_name", "description" => "Buyer's first name" },
                   { "name" => "organization_name", "description" => "The theater selling the pass" },
                   { "name" => "pass_name", "description" => "The pass, e.g. Twilight Punch Card" },
                   { "name" => "credits_words", "description" => "e.g. 5 credits, or a seat at up to 8 shows" },
                   { "name" => "covers", "description" => "The productions it covers" },
                   { "name" => "ends_on", "description" => "The day it ends" }) },
    { key: "ticket_pass_ending", name: "Credit pass ending soon", channel: "email",
      subject: "Your {{pass_name}} ends {{ends_on}}",
      body: %(<p>Hi {{first_name}},</p><p>Your {{pass_name}} from {{organization_name}} ends {{ends_on}}, and you have {{credits_left}} left. <a href="{{pass_url}}">Pick your shows</a> before then; credits you don't use by the end are gone.</p>),
      variables: v({ "name" => "first_name", "description" => "Holder's first name" },
                   { "name" => "organization_name", "description" => "The theater" },
                   { "name" => "pass_name", "description" => "The pass" },
                   { "name" => "ends_on", "description" => "The day it ends" },
                   { "name" => "credits_left", "description" => "e.g. 2 credits" },
                   { "name" => "pass_url", "description" => "The holder's pass page" }) },
    { key: "ticket_event_reminder", name: "Ticket Event Reminder", channel: "email",
      subject: "Reminder: {{show_title}} is {{when}}",
      body: %(<p>Hi {{first_name}},</p><p>See you {{when}}! Here's everything for <strong>{{show_title}}</strong>, and your {{ticket_count}} again — show them at the door, on your phone or printed.</p>),
      variables: BUYER_VARS + v({ "name" => "when", "description" => "tomorrow, on Friday, or on Friday, October 10" }) },
    { key: "ticket_event_changed", name: "Ticketed Show Changed", channel: "email",
      subject: "{{show_title}}: new {{what_changed}}",
      body: %(<p>Hi {{first_name}},</p><p><strong>{{show_title}}</strong> has a new {{what_changed}}. Your tickets were for {{was}}; here's where things stand now. They still work, so there's nothing you need to do. If the change doesn't work for you, just reply to this email.</p>),
      variables: BUYER_VARS + v({ "name" => "what_changed", "description" => "date, time, place, or a combination" }, { "name" => "was", "description" => "The date, time and place the buyer was told" }, { "name" => "now", "description" => "The date, time and place now" }) },
    { key: "ticket_order_moved", name: "Ticket Order Moved", channel: "email",
      subject: "Your tickets moved to {{show_date}}: {{show_title}}",
      body: %(<p>Hi {{first_name}},</p><p>{{organization_name}} moved your {{ticket_count}} for <strong>{{show_title}}</strong> to a new date. They were for {{was}}; here's the new one.</p>{{#refund_amount}}<p>The new tickets cost less, so we refunded the {{refund_amount}} difference to the card you paid with. It usually shows up within 5 to 10 business days.</p>{{/refund_amount}}<p>Your new tickets are below. If you show the codes from an earlier email at the door, they bring up these tickets too.</p>),
      variables: BUYER_VARS + v({ "name" => "was", "description" => "The date and time the old tickets were for" }, { "name" => "refund_amount", "description" => "The difference refunded, if any" }) },
    { key: "ticket_order_refunded", name: "Ticket Order Refunded", channel: "email",
      subject: "Your refund from {{organization_name}}",
      body: %(<p>Hi {{first_name}},</p><p>{{organization_name}} refunded <strong>{{refund_amount}}</strong> for {{ticket_count}} to <strong>{{show_title}}</strong> on {{show_date}}. {{refund_where}}</p>{{#refund_message}}<p>{{refund_message}}</p>{{/refund_message}}<p style="color:#6b7280;font-size:12px">Order {{order_code}} · <a href="{{order_url}}">View your order</a></p>),
      variables: BUYER_VARS + v({ "name" => "refund_amount", "description" => "What was refunded" }, REFUND_WHERE_VAR, { "name" => "refund_message", "description" => "The manager's message to the buyer, if any" }) },
    { key: "ticket_order_retyped", name: "Ticket Order Changed to Another Ticket Type", channel: "email",
      subject: "Your new tickets for {{show_title}}",
      body: %(<p>Hi {{first_name}},</p><p>{{organization_name}} changed your {{ticket_count}} for <strong>{{show_title}}</strong> on {{show_date}} from {{was_type}} to {{new_type}}. Same show, same time.</p>{{#refund_amount}}<p>The new tickets cost less, so we refunded the {{refund_amount}} difference to the card you paid with. It usually shows up within 5 to 10 business days.</p>{{/refund_amount}}<p>Your new tickets are below. If you show the codes from an earlier email at the door, they bring up these tickets too.</p>),
      variables: BUYER_VARS + v({ "name" => "was_type", "description" => "The ticket type they had, e.g. Splatter Zone" }, { "name" => "new_type", "description" => "The ticket type they have now, e.g. General Admission" },
                                { "name" => "refund_amount", "description" => "The difference refunded, if any" }) },
    { key: "ticket_order_canceled", name: "Ticket Order Canceled (nothing paid)", channel: "email",
      subject: "Your tickets for {{show_title}} were canceled",
      body: %(<p>Hi {{first_name}},</p><p>{{organization_name}} canceled your {{ticket_count}} for <strong>{{show_title}}</strong> on {{show_date}} at {{show_time}}. They no longer work at the door.</p>{{#refund_message}}<p>{{refund_message}}</p>{{/refund_message}}<p style="color:#6b7280;font-size:12px">Order {{order_code}} · <a href="{{order_url}}">View your order</a></p>),
      variables: BUYER_VARS + v({ "name" => "refund_message", "description" => "The manager's message to them, if any" }) },
    { key: "ticket_event_canceled", name: "Ticketed Show Canceled", channel: "email",
      subject: "{{show_title}} on {{show_date}} is canceled",
      body: %(<p>Hi {{first_name}},</p><p>We're sorry: <strong>{{show_title}}</strong> on {{show_date}} at {{show_time}} is canceled.</p><p>We've refunded {{refund_amount}} for your {{ticket_count}}. {{refund_where}}</p><p>We hope to see you at another show soon.</p><p>{{organization_name}}</p>),
      variables: BUYER_VARS + v({ "name" => "refund_amount", "description" => "What was refunded" }, REFUND_WHERE_VAR) },
    { key: "ticket_gift_certificate_issued", name: "Gift certificate issued", channel: "email",
      subject: "A gift certificate from {{organization_name}}",
      body: %(<p>Hi {{first_name}},</p><p>You have a <strong>{{amount}}</strong> gift certificate from {{organization_name}}. Its code is <strong style="font-family:monospace;letter-spacing:.05em">{{code}}</strong>.</p><p>It's good for {{good_for}}. To use it, pick your tickets at <a href="{{box_office_url}}">{{organization_name}}'s box office</a> and type the code on the checkout page, under the total. It pays as much of the order as it has, and anything left stays on the code for next time.</p>),
      variables: v({ "name" => "first_name", "description" => "Recipient's first name" },
                   { "name" => "organization_name", "description" => "The theater that issued it" },
                   { "name" => "amount", "description" => "What it's worth, e.g. $50.00" },
                   { "name" => "code", "description" => "The code, e.g. GIFT-7K3M-Q9XD-N4PW" },
                   { "name" => "good_for", "description" => "The shows it's good for, in words" },
                   { "name" => "box_office_url", "description" => "The theater's box office page" }) },

    # --- The theater (TicketingNotifier). Tables arrive ready-made.
    { key: "ticketing_sale", name: "Ticketing: each online sale", channel: "email",
      subject: "{{ticket_count}} sold: {{show_title}}, {{show_date}}",
      body: %(<p><strong>{{buyer_name}}</strong> bought {{ticket_summary}}{{#products}} and {{products}}{{/products}} for <strong>{{show_title}}</strong> on {{show_date}} at {{show_time}}.</p><p>They paid {{order_total}}; you keep {{org_net}}. {{sold_line}}{{#products_sold}} · {{products_sold}} sold so far{{/products_sold}}.</p><p><a href="{{order_url}}">View the order</a> · <a href="{{show_url}}">Open this show's ticketing</a></p>#{FOOTER}),
      variables: SHOW_VARS + v(:buyer_name, :ticket_count, :ticket_summary, :products, :order_total, :org_net, :sold_line, :products_sold, :order_url) },
    { key: "ticketing_door_sale", name: "Ticketing: each door sale", channel: "email",
      subject: "Door sale: {{ticket_count}} for {{show_title}}, {{show_date}}",
      body: %(<p><strong>{{seller_name}}</strong> sold {{ticket_summary}}{{#products}} and {{products}}{{/products}} at the door for <strong>{{show_title}}</strong> on {{show_date}} at {{show_time}}, paid by {{payment_method}}{{#buyer_name}}, to {{buyer_name}}{{/buyer_name}}.</p><p>They paid {{order_total}}; you keep {{org_net}}. {{sold_line}}{{#products_sold}} · {{products_sold}} sold so far{{/products_sold}}.</p><p><a href="{{order_url}}">View the order</a> · <a href="{{show_url}}">Open this show's ticketing</a></p>#{FOOTER}),
      variables: SHOW_VARS + v(:seller_name, :payment_method, :buyer_name, :ticket_count, :ticket_summary, :products, :order_total, :org_net, :sold_line, :products_sold, :order_url) },
    { key: "ticketing_comp_issued", name: "Ticketing: each comp issued", channel: "email",
      subject: "{{ticket_count}} issued: {{show_title}}, {{show_date}}",
      body: %(<p><strong>{{giver_name}}</strong> issued {{ticket_count}} for <strong>{{show_title}}</strong> on {{show_date}} at {{show_time}}: {{recipients}}.</p><p>{{sold_line}}.</p><p><a href="{{show_url}}">Open this show's ticketing</a></p>#{FOOTER}),
      variables: SHOW_VARS + v(:giver_name, :ticket_count, :recipients, :sold_line) },
    { key: "ticketing_pass_redeemed", name: "Ticketing: each pass redeemed", channel: "email",
      subject: "Pass redeemed: {{show_title}}, {{show_date}}",
      body: %(<p><strong>{{holder_name}}</strong> used {{pass_name}} for {{ticket_count}} to <strong>{{show_title}}</strong> on {{show_date}} at {{show_time}}, {{where_used}}.{{#credits_left}} {{credits_left}}.{{/credits_left}}</p><p>{{sold_line}}.</p><p><a href="{{order_url}}">View the order</a> · <a href="{{show_url}}">Open this show's ticketing</a></p>#{FOOTER}),
      variables: SHOW_VARS + v(:holder_name, :pass_name, :ticket_count, :where_used, :credits_left, :sold_line, :order_url) },
    { key: "ticketing_daily_summary", name: "Ticketing: daily summary", channel: "email",
      subject: "Ticket sales for {{date_label}}: {{tickets_sold}} sold, {{ticket_sales}}",
      body: %(<p>Here's how ticketing went on <strong>{{date_label}}</strong>: {{tickets_sold}} tickets sold for {{ticket_sales}}{{#products_sold}}, plus {{products_sold}} for {{product_sales}}{{/products_sold}}{{#refunded}}; {{refunded}} refunded{{/refunded}}.</p>{{yesterday_table}}{{refunds_table}}<p style="margin-top:16px"><a href="{{ticketing_url}}">Open Ticketing</a></p>#{FOOTER}),
      variables: v(:date_label, :tickets_sold, :ticket_sales, :products_sold, :product_sales, :refunded, :yesterday_table, :refunds_table, :ticketing_url) },
    { key: "ticketing_show_day", name: "Ticketing: show day", channel: "email",
      subject: "Today: {{show_title}} — {{sold_line}}",
      body: %(<p><strong>{{show_title}}</strong> is today at {{show_time}}. {{sold_line}}{{#comps}}, {{comps}} of them comps{{/comps}}{{#products_sold}}; {{products_sold}} pre-bought{{/products_sold}}.</p>{{sales_table}}<p style="margin-top:16px"><a href="{{door_list_url}}">Print the door list</a> · <a href="{{show_url}}">Open this show's ticketing</a></p>#{FOOTER}),
      variables: SHOW_VARS + v(:sold_line, :comps, :products_sold, :sales_table, :door_list_url) },
    { key: "ticketing_after_show", name: "Ticketing: show summary", channel: "email",
      subject: "Show summary: {{show_title}}, {{show_date}}",
      body: %(<p><strong>{{show_title}}</strong> on {{show_date}}: {{sold}} tickets sold, {{checked_in}} checked in{{#no_shows}}, {{no_shows}} didn't come{{/no_shows}}{{#comps}}, {{comps}} comps{{/comps}}.</p>{{sales_table}}<p style="margin-top:16px">You keep <strong>{{org_net}}</strong>, now in your available balance.</p><p><a href="{{show_url}}">Open this show's ticketing</a></p>#{FOOTER}),
      variables: SHOW_VARS + v(:sold, :checked_in, :no_shows, :comps, :sales_table, :org_net) },
    { key: "ticketing_sold_out", name: "Ticketing: sold out", channel: "email",
      subject: "Sold out: {{what}}, {{show_title}} on {{show_date}}",
      body: %(<p>{{what}} for <strong>{{show_title}}</strong> on {{show_date}} just sold out. {{sold_line}}.</p><p><a href="{{show_url}}">Open this show's ticketing</a></p>#{FOOTER}),
      variables: SHOW_VARS + v(:what, :sold_line) },
    { key: "ticketing_almost_sold_out", name: "Ticketing: almost sold out", channel: "email",
      subject: "Only {{remaining}} left: {{show_title}}, {{show_date}}",
      body: %(<p><strong>{{show_title}}</strong> on {{show_date}} is nearly full: {{remaining}} seats left, {{sold_line}}.</p><p><a href="{{show_url}}">Open this show's ticketing</a></p>#{FOOTER}),
      variables: SHOW_VARS + v(:remaining, :sold_line) },
    { key: "ticketing_sales_opened", name: "Ticketing: sales opened", channel: "email",
      subject: "On sale now: {{show_title}}, {{show_date}}",
      body: %(<p>Tickets for <strong>{{show_title}}</strong> on {{show_date}} at {{show_time}} are on sale now, as scheduled.</p>{{tiers_table}}<p style="margin-top:16px"><a href="{{public_url}}">The ticket page</a> · <a href="{{show_url}}">Open this show's ticketing</a></p>#{FOOTER}),
      variables: SHOW_VARS + v(:tiers_table, :public_url) },
    { key: "ticketing_refund_issued", name: "Ticketing: refund given", channel: "email",
      subject: "Refund: {{amount}} to {{buyer_name}}",
      body: %(<p>{{refunded_by}} refunded <strong>{{amount}}</strong> to <strong>{{buyer_name}}</strong> for <strong>{{show_title}}</strong> on {{show_date}}: {{what}}{{#fees_kept}}, fees kept{{/fees_kept}}.{{#reason}} Note: {{reason}}.{{/reason}}</p><p>Order {{order_code}}. {{money_note}}</p><p><a href="{{order_url}}">View the order</a></p>#{FOOTER}),
      variables: SHOW_VARS + v(:buyer_name, :amount, :what, :fees_kept, :reason, :refunded_by, :order_code, :money_note, :order_url) },
    { key: "ticketing_refund_problem", name: "Ticketing: refund problem", channel: "email",
      subject: "A refund didn't go through: {{buyer_name}}",
      body: %(<p>Refunding {{amount}} to {{buyer_name}} for <strong>{{show_title}}</strong> on {{show_date}} didn't go through: {{problem}}</p><p>They haven't been refunded yet. <a href="{{order_url}}">Open the order</a> to try again.</p>#{FOOTER}),
      variables: SHOW_VARS + v(:buyer_name, :amount, :problem, :order_url) },
    { key: "ticketing_dispute", name: "Ticketing: disputed charge", channel: "email",
      subject: "{{headline}}: {{buyer_name}}, {{amount}}",
      body: %(<p>{{explanation}}</p><p>{{disputed_line}}, {{buyer_name}}, {{amount}}.</p><p><a href="{{record_url}}">{{view_text}}</a></p>#{FOOTER}),
      variables: SHOW_VARS + v(:headline, :explanation, :disputed_line, :buyer_name, :amount, :view_text, :record_url, :order_code, :order_url) },
    { key: "ticketing_withdrawal", name: "Ticketing: withdrawal", channel: "email",
      subject: "{{headline}}",
      body: %(<p>{{explanation}}</p><p><a href="{{balance_url}}">Your CocoScout balance</a></p>#{FOOTER}),
      variables: v(:headline, :explanation, :balance_url) },
    { key: "ticketing_cancellation_done", name: "Ticketing: show cancellation done", channel: "email",
      subject: "{{show_title}}, {{show_date}}: {{refunded_count}} refunded",
      body: %(<p>Canceling <strong>{{show_title}}</strong> on {{show_date}} is done: {{refunded_count}} refunded, {{refunded_amount}} in all.{{#failed_count}} {{failed_count}} couldn't be refunded; open each order to try again.{{/failed_count}}</p><p><a href="{{orders_url}}">Orders for this show</a></p>#{FOOTER}),
      variables: SHOW_VARS + v(:refunded_count, :refunded_amount, :failed_count, :orders_url) },

    # --- The waitlist (advanced ticketing plan §7b), in the organization's frame.
    { key: "ticket_waitlist_joined", name: "Waitlist: you're on the list", channel: "email",
      subject: "You're on the list for {{show_title}}",
      body: %(<p>Hi {{first_name}},</p><p>You're on the waitlist for <strong>{{show_title}}</strong> on {{show_date}} at {{show_time}}, for {{ticket_count}}. If seats come back, we'll email you.</p><p><a href="{{waitlist_url}}">Your place on the list</a> (leave it there any time).</p>),
      variables: v(:first_name, :organization_name, :show_title, :show_date, :show_time, :ticket_count, :waitlist_url, :show_page_url) },
    { key: "ticket_waitlist_offer", name: "Waitlist: seats are yours for a while", channel: "email",
      subject: "Seats opened up: {{show_title}}, {{show_date}}",
      body: %(<p>Hi {{first_name}},</p><p>Seats came back for <strong>{{show_title}}</strong> on {{show_date}} at {{show_time}}: {{ticket_count}} are held for you until {{offer_until}}.</p><p><a href="{{checkout_url}}">Purchase your tickets</a></p><p>If you don't, they go to the next person on the list.</p>),
      variables: v(:first_name, :organization_name, :show_title, :show_date, :show_time, :ticket_count, :offer_until, :minutes, :checkout_url, :waitlist_url) },
    { key: "ticket_waitlist_seats_back", name: "Waitlist: seats are back, for everyone waiting", channel: "email",
      subject: "Seats are back: {{show_title}}, {{show_date}}",
      body: %(<p>Hi {{first_name}},</p><p>Seats came back for <strong>{{show_title}}</strong> on {{show_date}} at {{show_time}}. Everyone on the waitlist is getting this email, and the seats go to whoever purchases them first.</p><p><a href="{{show_page_url}}">Purchase tickets</a></p>),
      variables: v(:first_name, :organization_name, :show_title, :show_date, :show_time, :ticket_count, :show_page_url, :waitlist_url) },
    { key: "ticketing_waitlist_seats", name: "Ticketing: seats came back with people waiting", channel: "email",
      subject: "{{seats}} came back: {{show_title}}, {{show_date}}",
      body: %(<p>{{seats}} came back for <strong>{{show_title}}</strong> on {{show_date}} at {{show_time}}, and {{parties}} on the waitlist is waiting. This date's waitlist is yours to offer: choose who gets them.</p><p><a href="{{show_url}}">The waitlist</a></p>#{FOOTER}),
      variables: SHOW_VARS + v(:seats, :parties, :show_url) },
    { key: "ticket_waitlist_missed", name: "Waitlist: the offer passed", channel: "email",
      subject: "Those seats went to the next person: {{show_title}}",
      body: %(<p>Hi {{first_name}},</p><p>The seats we held for <strong>{{show_title}}</strong> on {{show_date}} weren't bought in time, so they went to the next person on the list. <a href="{{show_page_url}}">The show's page</a> has every date on sale.</p>),
      variables: v(:first_name, :organization_name, :show_title, :show_date, :show_time, :show_page_url) },
    { key: "ticket_waitlist_note", name: "Waitlist: a note from the box office", channel: "email",
      subject: "About {{show_title}} on {{show_date}}",
      body: %(<p>Hi {{first_name}},</p><p>You're on the waitlist for {{show_title}} on {{show_date}}. {{message}}</p>),
      variables: v(:first_name, :organization_name, :show_title, :show_date, :message) },

    # --- Subscriptions (advanced ticketing §2a).
    { key: "ticket_subscription_welcome", name: "Subscription: welcome", channel: "email",
      subject: "Your seats for {{pass_name}}",
      body: %(<p>Hi {{first_name}},</p><p>You're subscribed to {{pass_name}} at {{organization_name}}: {{seats}}, yours at all {{show_count}} shows. Each show's tickets are on <a href="{{subscription_url}}">your subscription page</a>, and they're emailed to you too.</p><p>Next season, you'll hear from us first: your seats are held for you to renew.</p>),
      variables: v(:first_name, :organization_name, :pass_name, :seats, :show_count, :subscription_url) },
    { key: "ticket_subscription_renewal", name: "Subscription: renew your seats", channel: "email",
      subject: "Your seats are waiting: {{new_pass_name}}",
      body: %(<p>Hi {{first_name}},</p><p>{{new_pass_name}} is here, and {{seats}} are held for you until {{closes_on}}. <a href="{{subscription_url}}">Renew your seats</a> and they're yours again at every show. After {{closes_on}} they go on general sale.</p><p>Want different seats? Request them on the same page, and the box office will answer before then.</p>),
      variables: v(:first_name, :organization_name, :pass_name, :seats, :show_count, :subscription_url, :new_pass_name, :closes_on) },
    # The season redrawn (Tim, 2026-12-09): subscribers who choose their
    # dates, and a request for other seats answered by the box office.
    { key: "ticket_subscription_welcome_choose", name: "Subscription: welcome, for a subscriber who chooses their dates", channel: "email",
      subject: "You're subscribed: {{pass_name}}",
      body: %(<p>Hi {{first_name}},</p><p>You're subscribed to {{pass_name}} at {{organization_name}}: {{seat_count}} in {{zone_name}} at each of {{show_count}} shows.</p><p><a href="{{subscription_url}}">Choose a date and your seats</a> for each show whenever you're ready. Each show's tickets are emailed to you as you choose it.</p>),
      variables: v(:first_name, :organization_name, :pass_name, :seat_count, :zone_name, :show_count, :subscription_url) },
    { key: "ticket_subscription_renewal_choose", name: "Subscription: renew, for a subscriber who chooses their dates", channel: "email",
      subject: "Renew your subscription: {{new_pass_name}}",
      body: %(<p>Hi {{first_name}},</p><p>{{new_pass_name}} is here. <a href="{{subscription_url}}">Renew your subscription</a> by {{closes_on}} for {{seat_count}} in {{zone_name}}, and choose your dates and seats for each show as before.</p>),
      variables: v(:first_name, :organization_name, :pass_name, :seat_count, :zone_name, :subscription_url, :new_pass_name, :closes_on) },
    { key: "ticket_subscription_seats_changed", name: "Subscription: the box office changed the seats held for renewal", channel: "email",
      subject: "Your seats for {{new_pass_name}}",
      body: %(<p>Hi {{first_name}},</p><p>{{organization_name}} now holds {{seats}} for you for {{new_pass_name}} ({{series_name}}), until {{closes_on}}. <a href="{{subscription_url}}">Renew your seats</a> and they're yours at every show.</p>),
      variables: v(:first_name, :organization_name, :pass_name, :seats, :series_name, :subscription_url, :new_pass_name, :closes_on) },
    { key: "ticket_subscription_seat_request", name: "Subscription: a subscriber requested other seats (to the organization's managers)", channel: "message",
      subject: "{{subscriber_name}} requested other seats for {{new_pass_name}}",
      body: %(<p>{{subscriber_name}} holds {{seats}} for {{new_pass_name}} and requested other seats:</p><p>"{{note}}"</p><p><a href="{{renewal_url}}">Open the renewal</a></p>),
      variables: v(:subscriber_name, :seats, :new_pass_name, :note, :renewal_url) },

    # --- Donations (Tim, 2026-12-08). The tax sentence shows only when the
    # organization was a nonprofit whose donations are tax-deductible when
    # the gift was given, and is worded for its kind (NonprofitStatus).
    { key: "ticket_donation_thank_you", name: "Donation: thank you", channel: "email",
      subject: "Thank you for your donation to {{organization_name}}",
      body: %(<p>Hi {{first_name}},</p><p>Thank you for your donation of {{amount}} to {{organization_name}} on {{given_on}}{{#for_what}}, given at {{for_what}}{{/for_what}}.</p>{{#tax_receipt}}<p><strong>For your records:</strong> {{tax_sentence}}</p>{{/tax_receipt}}),
      variables: v({ "name" => "first_name", "description" => "The donor's first name" },
                   { "name" => "organization_name", "description" => "The organization the donation went to" },
                   { "name" => "amount", "description" => "What they gave, e.g. $22.00" },
                   { "name" => "given_on", "description" => "The day it was given, e.g. December 12, 2026" },
                   { "name" => "for_what", "description" => "The show it was given at (blank for the donation page)" },
                   { "name" => "tax_receipt", "description" => "Set when donations to the organization are tax-deductible (blank otherwise)" },
                   { "name" => "tax_sentence", "description" => "What a donor needs for their taxes: the organization's legal name, its status, its EIN, and what was received in exchange" }) },
    { key: "ticket_donation_with_tickets", name: "Donation: thank you, in a ticket email", channel: "email",
      subject: "Thank you for your donation",
      body: %(<p><strong>Thank you for your donation of {{amount}}</strong> to {{organization_name}} on {{given_on}}.{{#charged_with_tickets}} It was charged with your tickets, in one payment of {{charged_with_tickets}}.{{/charged_with_tickets}}</p>{{#tax_receipt}}<p><strong>For your records:</strong> {{tax_sentence}}</p>{{/tax_receipt}}),
      variables: v({ "name" => "organization_name", "description" => "The organization the donation went to" },
                   { "name" => "amount", "description" => "What they gave, e.g. $22.00" },
                   { "name" => "given_on", "description" => "The day it was given, e.g. December 12, 2026" },
                   { "name" => "charged_with_tickets", "description" => "The one payment for the tickets and the donation, e.g. $72.00 (blank when the tickets cost nothing)" },
                   { "name" => "tax_receipt", "description" => "Set when donations to the organization are tax-deductible (blank otherwise)" },
                   { "name" => "tax_sentence", "description" => "What a donor needs for their taxes: the organization's legal name, its status, its EIN, and what was received in exchange" }) },
    # Sixty days before a sales tax exemption certificate's last day
    # (NonprofitCertificateReminderJob): a notification, never an email.
    { key: "nonprofit_certificate_expiring", name: "Nonprofit: sales tax certificate ending", channel: "email",
      subject: "Your {{state}} sales tax certificate is good until {{last_day}}",
      body: %(<p>The {{state}} sales tax exemption certificate kept for {{organization_name}} is good until {{last_day}}. Once it is renewed, add the new one in Organization settings, under Nonprofit.</p>),
      variables: v({ "name" => "organization_name", "description" => "The organization the certificate is for" },
                   { "name" => "state", "description" => "The state that issued it, e.g. Florida" },
                   { "name" => "last_day", "description" => "The certificate's last day, e.g. March 31, 2029" }) },

    # A benefit ticket's receipt, in the ticket email (1.6, Nonprofits):
    # what was paid, the value received, and the donation, with the
    # sentence the IRS requires when a payment is part donation.
    { key: "ticket_benefit_receipt", name: "Benefit tickets: the receipt, in a ticket email", channel: "email",
      subject: "Your donation",
      body: %(<p><strong>Part of what you paid is a donation to {{organization_name}}.</strong></p><table role="presentation" cellpadding="0" cellspacing="0" style="width:100%;border:1px solid #e5e7eb;border-radius:8px;border-collapse:separate;margin:8px 0"><tr><td style="padding:8px 12px;border-bottom:1px solid #e5e7eb">You paid</td><td style="padding:8px 12px;border-bottom:1px solid #e5e7eb;text-align:right">{{paid}}</td></tr><tr><td style="padding:8px 12px;border-bottom:1px solid #e5e7eb">Value of what you received</td><td style="padding:8px 12px;border-bottom:1px solid #e5e7eb;text-align:right">{{value}}</td></tr><tr><td style="padding:8px 12px;font-weight:bold">Your donation</td><td style="padding:8px 12px;font-weight:bold;text-align:right">{{donation}}</td></tr></table>{{#tax_sentence}}<p>{{tax_sentence}}</p>{{/tax_sentence}}),
      variables: v({ "name" => "organization_name", "description" => "The organization the tickets are for" },
                   { "name" => "paid", "description" => "What was paid for the benefit tickets, e.g. $150.00" },
                   { "name" => "value", "description" => "The organization's estimate of what the buyer received, e.g. $40.00" },
                   { "name" => "donation", "description" => "What was paid less the value received, e.g. $110.00" },
                   { "name" => "tax_sentence", "description" => "The organization's status and how much of the payment is deductible (blank when its receipts carry no tax sentence)" }) },

    # The letter each donor gets when the year is over (1.6, Nonprofits).
    # The opening words are the organization's own when it wrote some; the
    # list, the tax sentence, and the signature are always there.
    { key: "donation_year_end_letter", name: "Donation: year-end letter", channel: "email",
      subject: "Your {{year}} donations to {{organization_name}}",
      body: %(<p>Dear {{first_name}},</p><p>{{message}}</p>{{donations_table}}{{#tax_sentence}}<p>{{tax_sentence}}</p>{{/tax_sentence}}<p>With thanks,<br>{{signer}}</p>{{#pdf_attached}}<p style="color:#6b7280;font-size:13px">This letter is attached as a PDF, for your records.</p>{{/pdf_attached}}),
      variables: v({ "name" => "first_name", "description" => "The donor's first name" },
                   { "name" => "organization_name", "description" => "The organization the donations went to" },
                   { "name" => "year", "description" => "The year the letter covers, e.g. 2026" },
                   { "name" => "message", "description" => "The letter's opening words: the organization's own, or the ones every letter starts with" },
                   { "name" => "donations_table", "description" => "Each donation with its date, what it was for, and its amount, then the total" },
                   { "name" => "tax_sentence", "description" => "What a donor needs for their taxes (blank when donations to the organization are not tax-deductible)" },
                   { "name" => "signer", "description" => "Who signs letters to donors, with their title, or the organization's name" },
                   { "name" => "pdf_attached", "description" => "Set when the letter is attached as a PDF" }) },

    # --- Memberships (advanced ticketing §2b).
    { key: "ticket_membership_welcome", name: "Membership: welcome", channel: "email",
      subject: "Welcome to {{level_name}} at {{organization_name}}",
      body: %(<p>Hi {{first_name}},</p><p>You're a member of {{organization_name}}: {{level_name}}, through {{ends_on}}. Your perks: {{perks}}.</p><p><a href="{{membership_url}}">Your membership card</a> has the details. When you purchase tickets, sign in to <a href="{{account_url}}">your account</a> with this email, and your perks apply at checkout.</p>),
      variables: v(:first_name, :organization_name, :level_name, :ends_on, :perks, :membership_url, :members_url, :account_url) },
    { key: "ticket_member_code", name: "Membership: sign-in code", channel: "email",
      subject: "Your {{organization_name}} code: {{code}}",
      body: %(<p>Your code to sign in at {{organization_name}} is <strong>{{code}}</strong>. It works for {{minutes}} minutes. If you didn't ask for it, ignore this email.</p>),
      variables: v(:organization_name, :code, :minutes) },
    { key: "ticket_membership_renewal", name: "Membership: time to renew", channel: "email",
      subject: "Your {{organization_name}} membership ends {{ends_on}}",
      body: %(<p>Hi {{first_name}},</p><p>Your {{level_name}} membership at {{organization_name}} ends {{ends_on}}. <a href="{{membership_url}}">Renew</a> and your perks ({{perks}}) carry straight on.</p>),
      variables: v(:first_name, :organization_name, :level_name, :ends_on, :perks, :membership_url) },

    # Renewing on the card and paying monthly (1.7). Every one says how to stop.
    { key: "ticket_plan_reminder", name: "Membership: renewal on the card is coming", channel: "email",
      subject: "Your {{organization_name}} membership renews on {{due_on}}",
      body: %(<p>Hi {{first_name}},</p><p>Your {{level_name}} membership at {{organization_name}} renews on {{due_on}}. We'll charge {{amount}} to {{card}}.</p><p>{{price_change}}</p><p>To stop renewing or change your card, open <a href="{{account_url}}">your account</a>. If you stop, you stay a member through {{through}}.</p>),
      variables: v(:first_name, :organization_name, :level_name, :due_on, :amount, :card, :price_change, :account_url, :through) },
    { key: "ticket_plan_renewal_receipt", name: "Membership: renewed on the card", channel: "email",
      subject: "Your {{organization_name}} membership renewed",
      body: %(<p>Hi {{first_name}},</p><p>Your {{level_name}} membership at {{organization_name}} renewed on {{paid_on}}. We charged {{amount}} to {{card}}, and you're a member through {{through}}.</p><p>If you didn't mean to renew, reply to this email within 14 days. To stop renewing from now on, open <a href="{{account_url}}">your account</a> and choose Stop renewing.</p>),
      variables: v(:first_name, :organization_name, :level_name, :paid_on, :amount, :card, :through, :next_on, :account_url) },
    { key: "ticket_plan_monthly_receipt", name: "Membership: a monthly payment", channel: "email",
      subject: "Your {{organization_name}} membership payment: {{amount}}",
      body: %(<p>Hi {{first_name}},</p><p>We charged {{amount}} to {{card}} on {{paid_on}} for your {{level_name}} membership at {{organization_name}}. The next payment is on {{next_on}}.</p><p>To stop paying monthly or change your card, open <a href="{{account_url}}">your account</a>. If you stop, you stay a member through {{through}}, and you aren't charged again.</p>),
      variables: v(:first_name, :organization_name, :level_name, :paid_on, :amount, :card, :through, :next_on, :account_url) },
    { key: "ticket_plan_failed", name: "Membership: a payment didn't go through", channel: "email",
      subject: "Your {{organization_name}} membership payment didn't go through",
      body: %(<p>Hi {{first_name}},</p><p>We couldn't charge {{amount}} to {{card}} for your {{level_name}} membership at {{organization_name}}. We'll try again in a few days.</p><p>To change your card, open <a href="{{account_url}}">your account</a>.</p>),
      variables: v(:first_name, :organization_name, :level_name, :amount, :card, :through, :account_url) },
    { key: "ticket_plan_failed_last", name: "Membership: payments stopped after three tries", channel: "email",
      subject: "Your {{organization_name}} membership wasn't renewed",
      body: %(<p>Hi {{first_name}},</p><p>We tried three times and couldn't charge {{amount}} to {{card}}, so your {{level_name}} membership at {{organization_name}} wasn't renewed. You won't be charged again.</p><p>To renew it yourself, open <a href="{{account_url}}">your account</a>.</p>),
      variables: v(:first_name, :organization_name, :level_name, :amount, :card, :through, :account_url) },
    { key: "ticket_plan_stopped", name: "Membership: renewing or monthly payments stopped", channel: "email",
      subject: "Your {{organization_name}} membership won't be charged again",
      body: %(<p>Hi {{first_name}},</p><p>Your {{level_name}} membership at {{organization_name}} won't be charged again. You stay a member through {{through}}.</p><p>To see your membership, open <a href="{{account_url}}">your account</a>.</p>),
      variables: v(:first_name, :organization_name, :level_name, :card, :through, :account_url) },
    { key: "ticket_plan_ended", name: "Membership: not renewed, and nothing charged", channel: "email",
      subject: "Your {{organization_name}} membership wasn't renewed",
      body: %(<p>Hi {{first_name}},</p><p>Your {{level_name}} membership at {{organization_name}} wasn't renewed, and nothing was charged. {{why}}</p><p>You stay a member through {{through}}. To renew it yourself, open <a href="{{account_url}}">your account</a>.</p>),
      variables: v(:first_name, :organization_name, :level_name, :why, :card, :through, :account_url) },
    { key: "ticket_plan_not_saved", name: "Membership: the card couldn't be saved", channel: "email",
      subject: "Your {{organization_name}} membership won't renew by itself",
      body: %(<p>Hi {{first_name}},</p><p>You're a member of {{organization_name}}, and your payment went through. We couldn't save your card, so your {{level_name}} membership won't be charged again. You're a member through {{through}}.</p><p>To see your membership, open <a href="{{account_url}}">your account</a>.</p>),
      variables: v(:first_name, :organization_name, :level_name, :card, :through, :account_url) },

    # A monthly donation (1.7, Ticketing::MonthlyGiving). Every one that can still be charged says how to stop.
    { key: "ticket_gift_monthly_receipt", name: "Monthly donation: a month's receipt", channel: "email",
      subject: "Thank you for your monthly donation to {{organization_name}}",
      body: %(<p>Hi {{first_name}},</p><p>Thank you for your donation of {{amount}} to {{organization_name}} on {{given_on}}. It's your monthly donation, charged to {{card}}. The next one is on {{next_on}}.</p>{{#tax_receipt}}<p><strong>For your records:</strong> {{tax_sentence}}</p>{{/tax_receipt}}<p><a href="{{stop_url}}">Stop giving monthly</a>. To change your card, open <a href="{{account_url}}">your account</a>.</p>),
      variables: v(:first_name, :organization_name, :amount, :given_on, :card, :next_on, :tax_receipt, :tax_sentence, :stop_url, :account_url) },
    { key: "ticket_gift_failed", name: "Monthly donation: a charge didn't go through", channel: "email",
      subject: "Your monthly donation to {{organization_name}} didn't go through",
      body: %(<p>Hi {{first_name}},</p><p>We couldn't charge {{amount}} to {{card}} for your monthly donation to {{organization_name}}. We'll try again in a few days.</p><p>To change your card, open <a href="{{account_url}}">your account</a>. <a href="{{stop_url}}">Stop giving monthly</a></p>),
      variables: v(:first_name, :organization_name, :amount, :card, :stop_url, :account_url) },
    { key: "ticket_gift_failed_last", name: "Monthly donation: stopped after three tries", channel: "email",
      subject: "Your monthly donation to {{organization_name}} has stopped",
      body: %(<p>Hi {{first_name}},</p><p>We tried three times and couldn't charge {{amount}} to {{card}}, so your monthly donation to {{organization_name}} has stopped. You won't be charged again, and everything you've given stays given.</p><p>To give again, open <a href="{{give_url}}">the donation page</a>.</p>),
      variables: v(:first_name, :organization_name, :amount, :card, :give_url) },
    { key: "ticket_gift_stopped", name: "Monthly donation: stopped", channel: "email",
      subject: "Your monthly donation to {{organization_name}} has stopped",
      body: %(<p>Hi {{first_name}},</p><p>Your monthly donation of {{amount}} to {{organization_name}} has stopped. You won't be charged again, and everything you've given stays given.</p><p>To give again, open <a href="{{give_url}}">the donation page</a>.</p>),
      variables: v(:first_name, :organization_name, :amount, :give_url) },
    { key: "ticket_gift_ended", name: "Monthly donation: the organization isn't taking donations", channel: "email",
      subject: "Your monthly donation to {{organization_name}} has stopped",
      body: %(<p>Hi {{first_name}},</p><p>{{organization_name}} isn't taking donations right now, so your monthly donation of {{amount}} has stopped. Nothing was charged this month, and you won't be charged again.</p>),
      variables: v(:first_name, :organization_name, :amount) },
    { key: "ticket_gift_not_saved", name: "Monthly donation: the card couldn't be saved", channel: "email",
      subject: "Your donation to {{organization_name}} won't repeat",
      body: %(<p>Hi {{first_name}},</p><p>Your donation of {{amount}} to {{organization_name}} went through. We couldn't save your card, so it won't repeat each month, and you won't be charged again.</p><p>To give monthly, open <a href="{{give_url}}">the donation page</a> and choose Give monthly.</p>),
      variables: v(:first_name, :organization_name, :amount, :give_url) },

    { key: "ticket_seats_changed", name: "Seats changed", channel: "email",
      subject: "Your seats changed: {{show_title}}, {{show_date}}",
      body: %(<p>Hi {{first_name}},</p><p>{{organization_name}} moved your seats for {{show_title}} on {{show_date}}: {{changes}}.</p><p>Your tickets and their codes are the same; the new seats are on them. <a href="{{order_url}}">Your tickets</a></p><p>Questions? Reply to this email.</p>),
      variables: v(:first_name, :organization_name, :show_title, :show_date, :changes, :order_url) },

    # --- Group sales (advanced ticketing §3): the leader's emails.
    { key: "ticket_group_booked", name: "Group sales: seats held", channel: "email",
      subject: "{{seat_words}} held for {{group_name}}: {{show_title}}, {{show_date}}",
      body: %(<p>Hi {{first_name}},</p><p>{{organization_name}} is holding {{seat_words}} for {{group_name}} at {{show_title}} on {{show_date}} at {{show_time}}.</p><p>Everything is on your group page: the invoice for {{amount}}, paying by card or bank transfer, and the names of the people coming.</p><p><a href="{{group_url}}">Your group page</a></p><p>Please pay by {{due_date}}. The seats are held until {{release_date}}; after that they go back on sale.</p>),
      variables: v(:first_name, :group_name, :organization_name, :show_title, :show_date, :show_time, :seat_words, :amount, :group_url, :due_date, :release_date) },
    { key: "ticket_group_changed", name: "Group sales: the booking changed", channel: "email",
      subject: "Your group booking changed: {{show_title}}, {{show_date}}",
      body: %(<p>Hi {{first_name}},</p><p>{{organization_name}} changed the booking for {{group_name}} at {{show_title}} on {{show_date}} at {{show_time}}. It is now {{seat_words}}, and the invoice is {{amount}}, due by {{due_date}}. The seats are held until {{release_date}}.</p><p>The invoice on your group page is the new one; an earlier one is cancelled.</p><p><a href="{{group_url}}">Your group page</a></p>),
      variables: v(:first_name, :group_name, :organization_name, :show_title, :show_date, :show_time, :seat_words, :amount, :group_url, :due_date, :release_date) },
    { key: "ticket_group_tickets_ready", name: "Group sales: tickets are ready", channel: "email",
      subject: "Your tickets for {{show_title}}, {{show_date}}",
      body: %(<p>Hi {{first_name}},</p><p>{{organization_name}} has issued {{seat_words}} for {{group_name}} at {{show_title}} on {{show_date}} at {{show_time}}.</p><p><a href="{{group_url}}">Your group page</a> has every ticket in one PDF to print or forward, and the names on them. At the door, the group's name is enough.</p>),
      variables: v(:first_name, :group_name, :organization_name, :show_title, :show_date, :show_time, :seat_words, :group_url) },
    { key: "ticket_group_release_warning", name: "Group sales: seats about to be released", channel: "email",
      subject: "{{release_date}}: the seats held for {{group_name}} go back on sale",
      body: %(<p>Hi {{first_name}},</p><p>{{organization_name}} is holding {{seat_words}} for {{group_name}} at {{show_title}} on {{show_date}}, and the invoice for {{amount}} hasn't been paid yet.</p><p>The seats are held until {{release_date}}. Pay by then and they're yours:</p><p><a href="{{group_url}}">Your group page</a></p><p>If the plans changed, reply to this email and {{organization_name}} will sort it out.</p>),
      variables: v(:first_name, :group_name, :organization_name, :show_title, :show_date, :seat_words, :amount, :group_url, :release_date) },
    { key: "ticket_group_released", name: "Group sales: seats released", channel: "email",
      subject: "The seats held for {{group_name}} were released",
      body: %(<p>Hi {{first_name}},</p><p>The {{seat_words}} {{organization_name}} was holding for {{group_name}} at {{show_title}} on {{show_date}} went back on sale, since the invoice wasn't paid by {{release_date}}. The invoice is cancelled; there's nothing to pay.</p><p>Still want to come? Tickets may still be available: <a href="{{show_page_url}}">{{show_title}}</a>. Or reply to this email and {{organization_name}} will help.</p>),
      variables: v(:first_name, :group_name, :organization_name, :show_title, :show_date, :seat_words, :release_date, :show_page_url) },

    # --- Invitations and producers.
    { key: "ticketing_door_invitation", name: "Ticketing: door access invitation", channel: "email",
      subject: "{{organization_name}} invited you to work the door",
      body: %(<p>Hi {{first_name}},</p><p>{{inviter_name}} at {{organization_name}} invited you to {{access_description}} at their shows, on your phone, with CocoScout.</p><p><a href="{{accept_url}}">Accept the invitation</a></p><p>You'll sign in, or make a free CocoScout account if you don't have one. Then open cocoscout.com/door on show nights.</p>),
      variables: v(:first_name, :inviter_name, :organization_name, :access_description, :accept_url) },
    { key: "ticket_sales_invitation", name: "Ticketing: sales viewer invitation", channel: "email",
      subject: "{{organization_name}} is sharing ticket sales for {{what}} with you",
      body: %(<p>Hi {{first_name}},</p><p>{{inviter_name}} at {{organization_name}} wants you to see how tickets are selling for {{what}}: how many are sold, who's coming, and how the night went.</p><p><a href="{{accept_url}}">See the sales</a></p><p>You'll sign in, or make a free CocoScout account if you don't have one. Then it's under Ticket Sales whenever you want a look.</p>),
      variables: v(:first_name, :inviter_name, :organization_name, :what, :accept_url) },
    { key: "ticket_sales_producer_daily", name: "Ticketing: producer's daily sales", channel: "email",
      subject: "Ticket sales for your shows at {{organization_name}}",
      body: %(<p>Hi {{first_name}},</p><p>Here's where your shows at {{organization_name}} stand this morning.</p>{{rows}}<p style="margin-top:16px"><a href="{{sales_url}}">See the details</a> · You requested this note; turn it off there any time.</p>),
      variables: v(:first_name, :organization_name, :rows, :sales_url) }
  ].freeze

  # Seeds whichever of these are missing; with overwrite, rewrites the words
  # of the ones named (or all), the way a copy revision ships.
  def self.ensure!(keys: nil, overwrite: false)
    TEMPLATES.each do |spec|
      next if keys && !keys.include?(spec[:key])

      template = ContentTemplate.find_or_initialize_by(key: spec[:key])
      next if template.persisted? && !overwrite

      template.assign_attributes(name: spec[:name], category: "ticketing", channel: spec[:channel], template_type: "structured",
                                 active: true, subject: spec[:subject], body: spec[:body], available_variables: spec[:variables])
      template.save!
    end
  end
end
