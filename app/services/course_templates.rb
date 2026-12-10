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
      body: %(<p>Hi {{first_name}},</p><p>{{organization_name}} has refunded your registration for <strong>{{course_title}}</strong>: {{refund_amount}}{{refund_how}}. Your spot is released.</p>),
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
      variables: WAITLIST_VARS + v({ "name" => "how_offers_work", "description" => "How a spot is offered: held for a number of hours, or by the organization" }) },
    { key: "course_waitlist_offer", name: "Course waitlist: a spot is yours for a while", channel: "email",
      subject: "A spot opened up in {{course_title}}",
      body: %(<p>Hi {{first_name}},</p><p>A spot opened up in <strong>{{course_title}}</strong> at {{organization_name}}, starting {{first_session}}. It is held for you until {{offer_until}}.</p><p><a href="{{register_url}}">Register now</a></p><p>If you don't register by then, the spot goes to the next person in line. Don't want it? <a href="{{waitlist_url}}">Pass it on now</a>.</p>),
      variables: WAITLIST_VARS + v({ "name" => "offer_until", "description" => "When the held spot runs out, e.g. Thursday, March 4 at 2:00 PM" }, { "name" => "register_url", "description" => "Link that registers them in the held spot" }) },
    { key: "course_waitlist_missed", name: "Course waitlist: the offer passed", channel: "email",
      subject: "That spot in {{course_title}} went to the next person",
      body: %(<p>Hi {{first_name}},</p><p>The spot we held for you in <strong>{{course_title}}</strong> wasn't taken in time, so it went to the next person in line. <a href="{{course_url}}">The course's page</a> has every run, and you can join the list for the next one there.</p>),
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
      subject: "Your request for a spot in {{course_title}}",
      body: %(<p>Hi {{first_name}},</p><p>{{organization_name}} has your request for a spot in <strong>{{course_title}}</strong>, starting {{first_session}}. {{organization_name}} approves each registration for this course.{{card_line}}</p><p>We'll email you as soon as there is an answer.</p>),
      variables: STUDENT_VARS + v({ "name" => "card_line", "description" => "With a price: a sentence saying the saved card is charged only on approval, and how much (blank for a course that costs nothing)" }) },
    { key: "course_request_declined", name: "Course request: not approved", channel: "email",
      subject: "Your request for {{course_title}}",
      body: %(<p>Hi {{first_name}},</p><p>{{organization_name}} wasn't able to approve your request for a spot in <strong>{{course_title}}</strong>. Nothing was charged. If you have questions, just reply to this email.</p>),
      variables: STUDENT_VARS },
    { key: "course_request_approved_pay", name: "Course request: approved, payment needed", channel: "email",
      subject: "You're approved for {{course_title}}: one step left",
      body: %(<p>Hi {{first_name}},</p><p>Good news: {{organization_name}} approved your request for <strong>{{course_title}}</strong>. The card you saved couldn't be charged, so your spot is held until {{pay_by}}.</p><p><a href="{{pay_url}}">Pay {{amount_paid}} to keep your spot</a></p>),
      variables: STUDENT_VARS + v({ "name" => "pay_by", "description" => "When the held spot runs out, e.g. Thursday, March 4 at 2:00 PM" }, { "name" => "pay_url", "description" => "Link to the checkout page" }) },
    { key: "course_request_team", name: "Course request: someone requested a spot (team)", channel: "message",
      subject: "{{person_name}} requested a spot in {{course_title}}",
      body: %(<p>{{person_name}} requested a spot in <strong>{{course_title}}</strong>. Their card is charged only if you approve.</p><p><a href="{{run_url}}">Approve or decline</a></p>),
      variables: v(:person_name, :course_title, :run_url) },
    { key: "course_waitlist_team", name: "Course waitlist: someone joined (team)", channel: "message",
      subject: "{{person_name}} joined {{list_name}} for {{course_title}}",
      body: %(<p>{{person_name}} joined {{list_name}} for <strong>{{course_title}}</strong>.</p><p><a href="{{list_url}}">See the list</a></p>),
      variables: v(:person_name, :course_title, { "name" => "list_name", "description" => "the waitlist, or the next run list" }, :list_url) }
  ].freeze

  WAITLIST_KEYS = %w[course_waitlist_joined course_waitlist_offer course_waitlist_missed course_next_run_joined course_next_run_open course_waitlist_team].freeze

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
