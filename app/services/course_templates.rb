# frozen_string_literal: true

# The words of every email a student gets about a course, in one place (as
# TicketingTemplates is for tickets). Each is a seeded ContentTemplate a
# theater can edit; CourseRegistrationMailer puts the when-and-where block,
# the sessions, the receipt and the Questions line under the words.
class CourseTemplates
  STUDENT_VARS = [
    { "name" => "first_name", "description" => "Student's first name" },
    { "name" => "organization_name", "description" => "The theater running the course" },
    { "name" => "course_title", "description" => "The course's title" },
    { "name" => "first_session", "description" => "The first (next) session, e.g. Tuesday, November 3 at 7:00 PM" },
    { "name" => "session_count", "description" => "e.g. 5 sessions" },
    { "name" => "venue", "description" => "Venue and room" },
    { "name" => "amount_paid", "description" => "What they paid, tax included, e.g. $108.00" },
    { "name" => "registration_url", "description" => "Link to their registration page" }
  ].freeze

  WAITLIST_VARS = [
    { "name" => "first_name", "description" => "Their first name" },
    { "name" => "organization_name", "description" => "The organization running the course" },
    { "name" => "course_title", "description" => "The course's title" },
    { "name" => "first_session", "description" => "The run's first session, e.g. Tuesday, November 3 at 7:00 PM" },
    { "name" => "course_url", "description" => "Link to the course's page" },
    { "name" => "waitlist_url", "description" => "Link to their place on the list, where they can leave it" }
  ].freeze

  def self.v(*names)
    names.map { |n| n.is_a?(Hash) ? n : { "name" => n.to_s, "description" => n.to_s.humanize } }
  end

  TEMPLATES = [
    { key: "course_registration_confirmed", name: "Course Registration Confirmed", channel: "email",
      subject: "You're registered for {{course_title}}",
      body: %(<p>Hi {{first_name}},</p><p>You're in: <strong>{{course_title}}</strong> at {{organization_name}}, {{session_count}} starting {{first_session}}. Here's everything you need, and your receipt.</p>),
      variables: STUDENT_VARS },
    { key: "course_registration_refunded", name: "Course Registration Refunded", channel: "email",
      subject: "Your refund for {{course_title}}",
      body: %(<p>Hi {{first_name}},</p><p>{{organization_name}} has refunded your registration for <strong>{{course_title}}</strong>: {{refund_amount}}{{refund_how}}. Your seat is released.</p>),
      variables: STUDENT_VARS + v({ "name" => "refund_amount", "description" => "What's going back, e.g. $108.00" }, { "name" => "refund_how", "description" => "How it comes back: to the card, within days (blank when paid another way)" }) },
    { key: "course_registration_removed", name: "Course Registration Removed", channel: "email",
      subject: "Your registration for {{course_title}}",
      body: %(<p>Hi {{first_name}},</p><p>{{organization_name}} has taken you off <strong>{{course_title}}</strong>. If that's a surprise, just reply to this email.</p>),
      variables: STUDENT_VARS },
    { key: "course_session_changed", name: "Course Session Changed", channel: "email",
      subject: "{{course_title}}: a session has a new {{what_changed}}",
      body: %(<p>Hi {{first_name}},</p><p>One of your <strong>{{course_title}}</strong> sessions has a new {{what_changed}}. It was {{was}}; it's now {{now}}. If the change doesn't work for you, just reply to this email.</p>),
      variables: STUDENT_VARS + v({ "name" => "what_changed", "description" => "date, time, place, or a combination" }, { "name" => "was", "description" => "When and where the session was" }, { "name" => "now", "description" => "When and where it is now" }) },
    { key: "course_session_canceled", name: "Course Session Canceled", channel: "email",
      subject: "{{course_title}}: {{sessions}} canceled",
      body: %(<p>Hi {{first_name}},</p><p>{{organization_name}} has canceled {{sessions}} of <strong>{{course_title}}</strong>. The rest of the course goes ahead as planned. Reply to this email with any questions.</p>),
      variables: STUDENT_VARS + v({ "name" => "sessions", "description" => "The canceled session(s), e.g. the Tuesday, November 10 session" }) },
    { key: "course_session_reminder", name: "Course Session Reminder", channel: "email",
      subject: "Reminder: {{course_title}} is {{when}}",
      body: %(<p>Hi {{first_name}},</p><p>See you {{when}}! Here's where and when for <strong>{{course_title}}</strong>.</p>),
      variables: STUDENT_VARS + v({ "name" => "when", "description" => "tomorrow, on Tuesday, or on Tuesday, November 10" }) },
    # --- A full run's waitlist and a course's next run list (CourseWaitlist).
    # People waiting have no account, so these go by email only.
    { key: "course_waitlist_joined", name: "Course waitlist: you're on the list", channel: "email",
      subject: "You're on the waitlist for {{course_title}}",
      body: %(<p>Hi {{first_name}},</p><p>You're on the waitlist for <strong>{{course_title}}</strong> at {{organization_name}}, starting {{first_session}}. {{how_offers_work}}</p><p>Changed your mind? <a href="{{waitlist_url}}">Leave the waitlist</a>.</p>),
      variables: WAITLIST_VARS + v({ "name" => "how_offers_work", "description" => "How a seat is offered: held for a number of hours, or by the organization" }) },
    { key: "course_waitlist_offer", name: "Course waitlist: a seat is yours for a while", channel: "email",
      subject: "A seat opened up in {{course_title}}",
      body: %(<p>Hi {{first_name}},</p><p>A seat opened up in <strong>{{course_title}}</strong> at {{organization_name}}, starting {{first_session}}. It is held for you until {{offer_until}}.</p><p><a href="{{register_url}}">Register now</a></p><p>If you don't register by then, the seat goes to the next person in line. Don't want it? <a href="{{waitlist_url}}">Pass it on now</a>.</p>),
      variables: WAITLIST_VARS + v({ "name" => "offer_until", "description" => "When the held seat runs out, e.g. Thursday, March 4 at 2:00 PM" }, { "name" => "register_url", "description" => "Link that registers them in the held seat" }) },
    { key: "course_waitlist_missed", name: "Course waitlist: the offer passed", channel: "email",
      subject: "That seat in {{course_title}} went to the next person",
      body: %(<p>Hi {{first_name}},</p><p>The seat we held for you in <strong>{{course_title}}</strong> wasn't taken in time, so it went to the next person in line. <a href="{{course_url}}">The course's page</a> has every run, and you can join the list for the next one there.</p>),
      variables: WAITLIST_VARS },
    { key: "course_next_run_joined", name: "Next run list: you're on the list", channel: "email",
      subject: "We'll email you when {{course_title}} runs again",
      body: %(<p>Hi {{first_name}},</p><p>You're on the list for the next run of <strong>{{course_title}}</strong> at {{organization_name}}. We'll email you when its registration opens.</p><p>Changed your mind? <a href="{{waitlist_url}}">Leave the list</a>.</p>),
      variables: WAITLIST_VARS },
    { key: "course_next_run_open", name: "Next run list: registration is open", channel: "email",
      subject: "{{course_title}} is open for registration",
      body: %(<p>Hi {{first_name}},</p><p>You asked to hear about the next run of <strong>{{course_title}}</strong> at {{organization_name}}. It starts {{first_session}}, and registration is open now.{{head_start_line}}</p><p><a href="{{register_url}}">Register now</a></p>),
      variables: WAITLIST_VARS + v({ "name" => "head_start_line", "description" => "With a head start: a sentence saying when registration opens to everyone else (blank otherwise)" }, { "name" => "register_url", "description" => "Link that opens registration for them" }) },
    # --- A course that approves each registration (CourseApproval).
    { key: "course_request_received", name: "Course request: we have it", channel: "email",
      subject: "Your request for a seat in {{course_title}}",
      body: %(<p>Hi {{first_name}},</p><p>{{organization_name}} has your request for a seat in <strong>{{course_title}}</strong>, starting {{first_session}}. {{organization_name}} approves each registration for this course.{{card_line}}</p><p>We'll email you as soon as there is an answer.</p>),
      variables: STUDENT_VARS + v({ "name" => "card_line", "description" => "With a price: a sentence saying the saved card is charged only on approval, and how much (blank for a course that costs nothing)" }) },
    { key: "course_request_declined", name: "Course request: not approved", channel: "email",
      subject: "Your request for {{course_title}}",
      body: %(<p>Hi {{first_name}},</p><p>{{organization_name}} wasn't able to approve your request for a seat in <strong>{{course_title}}</strong>. Nothing was charged. If you have questions, just reply to this email.</p>),
      variables: STUDENT_VARS },
    { key: "course_request_approved_pay", name: "Course request: approved, payment needed", channel: "email",
      subject: "You're approved for {{course_title}}: one step left",
      body: %(<p>Hi {{first_name}},</p><p>Good news: {{organization_name}} approved your request for <strong>{{course_title}}</strong>. The card you saved couldn't be charged, so your seat is held until {{pay_by}}.</p><p><a href="{{pay_url}}">Pay {{amount_paid}} to keep your seat</a></p>),
      variables: STUDENT_VARS + v({ "name" => "pay_by", "description" => "When the held seat runs out, e.g. Thursday, March 4 at 2:00 PM" }, { "name" => "pay_url", "description" => "Link to the checkout page" }) },
    { key: "course_request_team", name: "Course request: someone requested a seat (team)", channel: "message",
      subject: "{{person_name}} requested a seat in {{course_title}}",
      body: %(<p>{{person_name}} requested a seat in <strong>{{course_title}}</strong>. Their card is charged only if you approve.</p><p><a href="{{run_url}}">Approve or decline</a></p>),
      variables: v(:person_name, :course_title, :run_url) },
    # Paying for a course over time (1.7, CoursePaymentPlans).
    { key: "course_payment_reminder", name: "Course payments: a payment is coming", channel: "email",
      subject: "Your next payment for {{course_title}} is on {{due_on}}",
      body: %(<p>Hi {{first_name}},</p><p>Your next payment for <strong>{{course_title}}</strong> at {{organization_name}} is on {{due_on}}: {{amount}}, {{which}}, charged to {{card}}.</p><p>To change your card, open <a href="{{registration_url}}">your registration</a>.</p>),
      variables: STUDENT_VARS + v(:due_on, :amount, :which, :card) },
    { key: "course_payment_receipt", name: "Course payments: a payment's receipt", channel: "email",
      subject: "Your payment for {{course_title}}: {{amount}}",
      body: %(<p>Hi {{first_name}},</p><p>We charged {{amount}} to {{card}} on {{paid_on}} for <strong>{{course_title}}</strong> at {{organization_name}}: {{which}}. {{next_line}}</p><p>Your payments are on <a href="{{registration_url}}">your registration</a>.</p>),
      variables: STUDENT_VARS + v(:paid_on, :amount, :which, :card, :next_line) },
    { key: "course_payment_failed", name: "Course payments: a payment didn't go through", channel: "email",
      subject: "Your payment for {{course_title}} didn't go through",
      body: %(<p>Hi {{first_name}},</p><p>We couldn't charge {{amount}} to {{card}} for <strong>{{course_title}}</strong> at {{organization_name}}: {{which}}. We'll try again in a few days.</p><p>To change your card, open <a href="{{registration_url}}">your registration</a>. A new card is charged as soon as it's saved.</p>),
      variables: STUDENT_VARS + v(:amount, :which, :card) },
    { key: "course_payment_failed_last", name: "Course payments: a payment was missed after three tries", channel: "email",
      subject: "Your payment for {{course_title}} was missed",
      body: %(<p>Hi {{first_name}},</p><p>We tried three times and couldn't charge {{amount}} to {{card}} for <strong>{{course_title}}</strong>: {{which}}. You're still registered, and {{organization_name}} has been notified and will be in touch.</p><p>To pay it now, open <a href="{{registration_url}}">your registration</a> and change your card. A new card is charged as soon as it's saved.</p>),
      variables: STUDENT_VARS + v(:amount, :which, :card) },
    { key: "course_payments_stopped", name: "Course payments: the organization stopped them", channel: "email",
      subject: "No more payments for {{course_title}}",
      body: %(<p>Hi {{first_name}},</p><p>{{organization_name}} stopped the payments left for <strong>{{course_title}}</strong>. You paid {{paid_total}}, your card won't be charged again, and you're still registered.</p>),
      variables: STUDENT_VARS + v(:paid_total) },
    { key: "course_payment_missed_team", name: "Course payments: a student missed a payment (team)", channel: "message",
      subject: "{{person_name}} missed a payment for {{course_title}}",
      body: %(<p>{{person_name}}'s card couldn't be charged {{amount}} for <strong>{{course_title}}</strong> after three tries. {{person_name}} is still registered, and nothing changes until you choose.</p><p><a href="{{run_url}}">Open the run to try the card again, stop the payments, or refund and remove</a></p>),
      variables: v(:person_name, :course_title, :amount, :run_url) },
    { key: "course_waitlist_team", name: "Course waitlist: someone joined (team)", channel: "message",
      subject: "{{person_name}} joined {{list_name}} for {{course_title}}",
      body: %(<p>{{person_name}} joined {{list_name}} for <strong>{{course_title}}</strong>.</p><p><a href="{{list_url}}">See the list</a></p>),
      variables: v(:person_name, :course_title, { "name" => "list_name", "description" => "the waitlist, or the next run list" }, :list_url) }
  ].freeze

  WAITLIST_KEYS = %w[course_waitlist_joined course_waitlist_offer course_waitlist_missed course_next_run_joined course_next_run_open course_waitlist_team].freeze

  PAYMENT_PLAN_KEYS = %w[course_payment_reminder course_payment_receipt course_payment_failed course_payment_failed_last course_payments_stopped
                         course_payment_missed_team].freeze

  APPROVAL_KEYS = %w[course_request_received course_request_declined course_request_approved_pay course_request_team].freeze

  def self.ensure!(keys: nil, overwrite: false)
    TEMPLATES.each do |spec|
      next if keys && !keys.include?(spec[:key])

      template = ContentTemplate.find_or_initialize_by(key: spec[:key])
      next if template.persisted? && !overwrite

      template.assign_attributes(name: spec[:name], category: "courses", channel: spec[:channel], template_type: "structured",
                                 active: true, subject: spec[:subject], body: spec[:body], available_variables: spec[:variables])
      template.save!
    end
  end
end
