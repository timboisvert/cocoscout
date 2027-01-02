# frozen_string_literal: true

# The words of the emails about a transferred ticket (1.7 plan §6), as
# seeded ContentTemplates: the ticket arriving (transferred, or sent as a
# gift), the holder's reminder, the date moving or being canceled, the
# ticket no longer working, the buyer's receipt for a gift, and the buyer's
# note when a manager takes a ticket back. The mailer adds the show's when
# and where, each ticket's code, and the link to the holder's own page.
class TicketTransferTemplates
  RECEIVED = "ticket_transfer_received"
  GIFT = "ticket_gift_received"
  REMINDER = "ticket_transfer_reminder"
  DATE_CHANGED = "ticket_transfer_date_changed"
  DATE_CANCELED = "ticket_transfer_date_canceled"
  STOPPED = "ticket_transfer_stopped"
  TAKEN_BACK = "ticket_transfer_taken_back"
  RETURNED = "ticket_transfer_returned"
  GIFT_RECEIPT = "ticket_gift_receipt"

  VARIABLES = [
    { "name" => "first_name", "description" => "The first name of whoever the email is to" },
    { "name" => "from_name", "description" => "Who purchased the tickets" },
    { "name" => "to_name", "description" => "Who received the tickets" },
    { "name" => "organization_name", "description" => "The organization selling the tickets" },
    { "name" => "show_title", "description" => "The show's title" },
    { "name" => "show_date", "description" => "Day and date, e.g. Friday, October 10" },
    { "name" => "show_time", "description" => "Start time, e.g. 7:30 PM" },
    { "name" => "venue", "description" => "Venue and room" },
    { "name" => "ticket_count", "description" => "e.g. 2 tickets" },
    { "name" => "ticket_words", "description" => "a ticket, or 2 tickets" },
    { "name" => "ticket_this", "description" => "this ticket, or these tickets" },
    { "name" => "ticket_verb", "description" => "is or are, to match the tickets" },
    { "name" => "work_verb", "description" => "works or work, to match the tickets" },
    { "name" => "note", "description" => "The note or gift message, when there is one (blank otherwise)" },
    { "name" => "when", "description" => "today, tomorrow, or on Friday (the reminder)" },
    { "name" => "send_words", "description" => "When a gift is emailed: right away, or on a day (the buyer's receipt)" },
    { "name" => "tickets_url", "description" => "The page of whoever holds the tickets" },
    { "name" => "order_url", "description" => "The buyer's order page" }
  ].freeze

  TEMPLATES = [
    { key: RECEIVED, name: "Transferring tickets: a ticket arrives",
      subject: "{{from_name}} transferred you {{ticket_words}} for {{show_title}}",
      body: %(<p>Hi {{first_name}},</p><p>{{from_name}} transferred you {{ticket_words}} for <strong>{{show_title}}</strong> at {{organization_name}}. ) +
            %(It's yours now: show the code below when you arrive, on your phone or printed.</p>) +
            %({{#note}}<p><strong>A note from {{from_name}}:</strong> {{note}}</p>{{/note}}) },
    { key: GIFT, name: "Transferring tickets: tickets arrive as a gift",
      subject: "{{from_name}} sent you {{ticket_words}} for {{show_title}}",
      body: %(<p>Hi {{first_name}},</p><p>{{from_name}} sent you {{ticket_words}} for <strong>{{show_title}}</strong> at {{organization_name}} as a gift. ) +
            %(Show the codes below when you arrive, on your phone or printed.</p>) +
            %({{#note}}<p><strong>A message from {{from_name}}:</strong> {{note}}</p>{{/note}}) },
    { key: REMINDER, name: "Transferring tickets: the holder's reminder",
      subject: "{{show_title}} is {{when}}",
      body: %(<p>Hi {{first_name}},</p><p><strong>{{show_title}}</strong> at {{organization_name}} is {{when}}. ) +
            %(Here {{ticket_verb}} your {{ticket_count}} again: show the codes below when you arrive.</p>) },
    { key: DATE_CHANGED, name: "Transferring tickets: the date moved",
      subject: "{{show_title}} has a new date or time",
      body: %(<p>Hi {{first_name}},</p><p><strong>{{show_title}}</strong> at {{organization_name}} is now on {{show_date}} at {{show_time}}. ) +
            %(Your {{ticket_count}} still {{work_verb}}, and the codes are below.</p>) +
            %(<p>The order is {{from_name}}'s, so if you can't make the new time, a refund is {{from_name}}'s to request.</p>) },
    { key: DATE_CANCELED, name: "Transferring tickets: the date was canceled",
      subject: "{{show_title}} on {{show_date}} was canceled",
      body: %(<p>Hi {{first_name}},</p><p>{{organization_name}} canceled <strong>{{show_title}}</strong> on {{show_date}} at {{show_time}}, ) +
            %(so your {{ticket_count}} no longer {{work_verb}}.</p><p>The order is {{from_name}}'s, and {{organization_name}} notifies {{from_name}} about what happens to it.</p>) },
    { key: STOPPED, name: "Transferring tickets: the ticket no longer works",
      subject: "Your {{ticket_count}} for {{show_title}} no longer {{work_verb}}",
      body: %(<p>Hi {{first_name}},</p><p>Your {{ticket_count}} for <strong>{{show_title}}</strong> on {{show_date}} at {{organization_name}} no longer {{work_verb}}, ) +
            %(and the code you have won't get you in. {{organization_name}} refunded or canceled {{ticket_this}}.</p>) +
            %(<p>The order is {{from_name}}'s, and {{from_name}} can say more about what happened.</p>) },
    { key: TAKEN_BACK, name: "Transferring tickets: a ticket was taken back",
      subject: "Your {{ticket_count}} for {{show_title}} went back to {{from_name}}",
      body: %(<p>Hi {{first_name}},</p><p>{{organization_name}} moved your {{ticket_count}} for <strong>{{show_title}}</strong> on {{show_date}} back to {{from_name}}, whose order {{ticket_this}} came from. ) +
            %(The code you have won't get you in anymore.</p><p>{{from_name}} can say more about what happened.</p>) },
    { key: RETURNED, name: "Transferring tickets: the buyer's ticket is theirs again",
      subject: "Your ticket for {{show_title}} is yours again",
      body: %(<p>Hi {{first_name}},</p><p>{{organization_name}} took back the ticket for <strong>{{show_title}}</strong> that was transferred to {{to_name}}. ) +
            %(It's yours again, and {{to_name}}'s code no longer works.</p><p><a href="{{order_url}}">See your tickets</a></p>) },
    { key: GIFT_RECEIPT, name: "Transferring tickets: the buyer's receipt for a gift",
      subject: "Your gift to {{to_name}}: {{ticket_count}} for {{show_title}}",
      body: %(<p>Hi {{first_name}},</p><p>Your {{ticket_count}} for <strong>{{show_title}}</strong> at {{organization_name}} {{ticket_verb}} a gift to {{to_name}}. ) +
            %({{send_words}} The codes go to {{to_name}}, and this receipt is yours.</p>) +
            %({{#refund_policy}}<p><strong>Refund policy:</strong> {{refund_policy}}</p>{{/refund_policy}}) }
  ].freeze

  def self.ensure!(keys: nil, overwrite: false)
    TEMPLATES.each do |spec|
      next if keys && !keys.include?(spec[:key])

      template = ContentTemplate.find_or_initialize_by(key: spec[:key])
      next if template.persisted? && !overwrite

      template.assign_attributes(name: spec[:name], category: "ticketing", channel: "email", template_type: "structured",
                                 active: true, subject: spec[:subject], body: spec[:body],
                                 available_variables: VARIABLES + [ { "name" => "refund_policy", "description" => "The refund policy the order was purchased under (blank for $0 orders)" } ])
      template.save!
    end
  end
end
