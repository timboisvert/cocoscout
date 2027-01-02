# frozen_string_literal: true

# The words of the emails about a season or a multi-show pass paid over
# time (1.7 plan §7, Ticketing::SeatPayments), as seeded ContentTemplates:
# the first payment, the reminder 3 days before each one, each payment's
# receipt, a payment that didn't go through, the box office waiting for a
# payment, the last payment, and payments that ended unpaid. The mailer
# fills in the sentences that differ between held seats and a pass's credits.
# And two notifications to the organization's team (Ticketing::SeatPayments
# .notify_team): a payment missed after three tries, and a plan that ended
# unpaid by its day.
class TicketSeatPaymentTemplates
  STARTED = "ticket_seat_payment_started"
  REMINDER = "ticket_seat_payment_reminder"
  RECEIPT = "ticket_seat_payment_receipt"
  FAILED = "ticket_seat_payment_failed"
  FAILED_LAST = "ticket_seat_payment_failed_last"
  WAITING = "ticket_seat_payment_waiting"
  PAID_OFF = "ticket_seat_payment_paid_off"
  ENDED = "ticket_seat_payment_ended"
  # To the organization's team, as notifications (never an email): the
  # subject is what the notification says.
  MISSED_TEAM = "ticket_seat_payment_missed_team"
  ENDED_TEAM = "ticket_seat_payment_ended_team"
  TEAM_KEYS = [ MISSED_TEAM, ENDED_TEAM ].freeze

  TEAM_VARIABLES = [
    { "name" => "person_name", "description" => "The buyer" },
    { "name" => "pass_name", "description" => "The season or multi-show pass" },
    { "name" => "organization_name", "description" => "The organization" },
    { "name" => "amount", "description" => "The payment that didn't go through, e.g. $80.50" },
    { "name" => "last_day", "description" => "The day it must be paid off by" },
    { "name" => "ended_words", "description" => "What became of the seats or credits and of the money" },
    { "name" => "plans_url", "description" => "Plans and renewals" }
  ].freeze

  VARIABLES = [
    { "name" => "first_name", "description" => "The buyer's first name" },
    { "name" => "organization_name", "description" => "The organization selling the season or pass" },
    { "name" => "pass_name", "description" => "The season or multi-show pass" },
    { "name" => "amount", "description" => "This payment, e.g. $80.00" },
    { "name" => "card", "description" => "The saved card, e.g. the Visa ending 4242" },
    { "name" => "due_on", "description" => "The day of this payment" },
    { "name" => "paid_on", "description" => "The day this payment was made" },
    { "name" => "payment_words", "description" => "e.g. payment 2 of 3" },
    { "name" => "schedule", "description" => "Every payment with its day, as a list" },
    { "name" => "next_words", "description" => "The next payment and its day, or that this was the last" },
    { "name" => "last_day", "description" => "The day it must be paid off by" },
    { "name" => "held_words", "description" => "What is held or has arrived: seats, or a pass's credits" },
    { "name" => "unpaid_words", "description" => "What happens if it isn't paid off, as the buyer agreed to it" },
    { "name" => "ended_words", "description" => "What happened to the seats or credits and to the money when payments ended" },
    { "name" => "account_url", "description" => "The buyer's account page" }
  ].freeze

  TEMPLATES = [
    { key: STARTED, name: "Paid over time: the first payment",
      subject: "Your payments for {{pass_name}}",
      body: %(<p>Hi {{first_name}},</p><p>We charged {{amount}} to {{card}} for {{pass_name}} at {{organization_name}}. {{held_words}}</p>) +
            %(<p><strong>Your payments</strong></p>{{schedule}}<p>We'll remind you 3 days before each one. {{unpaid_words}}</p>) +
            %(<p>To change your card or pay the rest now, open <a href="{{account_url}}">your account</a>.</p>) },
    { key: REMINDER, name: "Paid over time: a payment is coming",
      subject: "{{amount}} for {{pass_name}} on {{due_on}}",
      body: %(<p>Hi {{first_name}},</p><p>On {{due_on}} we'll charge {{amount}} to {{card}}: {{payment_words}} for {{pass_name}} at {{organization_name}}.</p>) +
            %(<p>{{unpaid_words}}</p><p>To change your card or pay the rest now, open <a href="{{account_url}}">your account</a>.</p>) },
    { key: RECEIPT, name: "Paid over time: a payment's receipt",
      subject: "Your {{pass_name}} payment: {{amount}}",
      body: %(<p>Hi {{first_name}},</p><p>We charged {{amount}} to {{card}} on {{paid_on}}: {{payment_words}} for {{pass_name}} at {{organization_name}}. {{next_words}}</p>) +
            %(<p>{{held_words}}</p><p>To change your card or pay the rest now, open <a href="{{account_url}}">your account</a>.</p>) },
    { key: FAILED, name: "Paid over time: a payment didn't go through",
      subject: "Your {{pass_name}} payment didn't go through",
      body: %(<p>Hi {{first_name}},</p><p>We couldn't charge {{amount}} to {{card}} for {{pass_name}} at {{organization_name}}. We'll try again in a few days.</p>) +
            %(<p>{{unpaid_words}}</p><p>To change your card or pay the rest now, open <a href="{{account_url}}">your account</a>.</p>) },
    { key: FAILED_LAST, name: "Paid over time: three tries didn't go through",
      subject: "Your {{pass_name}} payment still hasn't gone through",
      body: %(<p>Hi {{first_name}},</p><p>We tried three times and couldn't charge {{amount}} to {{card}} for {{pass_name}} at {{organization_name}}. We won't try that card again by ourselves.</p>) +
            %(<p>{{unpaid_words}}</p><p>To pay, open <a href="{{account_url}}">your account</a>, change your card, and choose Pay the rest now.</p>) },
    { key: WAITING, name: "Paid over time: the box office is waiting for a payment",
      subject: "We'll try your {{pass_name}} payment again",
      body: %(<p>Hi {{first_name}},</p><p>{{organization_name}} is waiting for your payment of {{amount}} for {{pass_name}}, so we'll try {{card}} again.</p>) +
            %(<p>{{unpaid_words}}</p><p>To change your card or pay the rest now, open <a href="{{account_url}}">your account</a>.</p>) },
    { key: PAID_OFF, name: "Paid over time: the last payment",
      subject: "{{pass_name}} is paid off",
      body: %(<p>Hi {{first_name}},</p><p>We charged {{amount}} to {{card}} on {{paid_on}}, and {{pass_name}} at {{organization_name}} is paid off. You won't be charged again.</p>) +
            %(<p>{{held_words}}</p><p>Everything is in <a href="{{account_url}}">your account</a>.</p>) },
    { key: ENDED, name: "Paid over time: payments ended before it was paid off",
      subject: "Your payments for {{pass_name}} have ended",
      body: %(<p>Hi {{first_name}},</p><p>{{pass_name}} at {{organization_name}} wasn't paid off by {{last_day}}, so your payments have ended and you won't be charged again.</p>) +
            %(<p>{{ended_words}}</p><p>If you have a question, reply to this email.</p>) },
    { key: MISSED_TEAM, name: "Paid over time: a buyer missed a payment (team)", channel: "message", variables: TEAM_VARIABLES,
      subject: "{{person_name}} missed a payment for {{pass_name}}",
      body: %(<p>{{person_name}}'s card couldn't be charged {{amount}} for <strong>{{pass_name}}</strong> after three tries, and it isn't tried again by itself. ) +
            %(If it isn't paid off by {{last_day}}, the payments end.</p>) +
            %(<p><a href="{{plans_url}}">Open Plans and renewals to wait for the payment or end the plan</a></p>) },
    { key: ENDED_TEAM, name: "Paid over time: payments ended before it was paid off (team)", channel: "message", variables: TEAM_VARIABLES,
      subject: "{{person_name}}'s payments for {{pass_name}} ended unpaid",
      body: %(<p><strong>{{pass_name}}</strong> wasn't paid off by {{last_day}}, so {{person_name}}'s payments ended. {{ended_words}}</p>) +
            %(<p><a href="{{plans_url}}">Open Plans and renewals</a></p>) }
  ].freeze

  def self.ensure!(keys: nil, overwrite: false)
    TEMPLATES.each do |spec|
      next if keys && !keys.include?(spec[:key])

      template = ContentTemplate.find_or_initialize_by(key: spec[:key])
      next if template.persisted? && !overwrite

      template.assign_attributes(name: spec[:name], category: "ticketing", channel: spec[:channel] || "email", template_type: "structured",
                                 active: true, subject: spec[:subject], body: spec[:body], available_variables: spec[:variables] || VARIABLES)
      template.save!
    end
  end
end
