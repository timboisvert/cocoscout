# frozen_string_literal: true

RSpec.configure do |config|
  config.before(:suite) do
    DatabaseCleaner.strategy = :transaction
    DatabaseCleaner.clean_with(:deletion)

    # Seed content templates after database is cleaned
    seed_content_templates
  end

  # Examples tagged `no_transaction: true` (threaded/concurrency tests) commit
  # for real so other DB connections can see their rows; they're cleaned by
  # deletion instead. Pair the tag with `uses_transaction "<example name>"` so
  # rspec-rails fixture wrapping stays out of the way too.
  config.before(:each) do |example|
    DatabaseCleaner.strategy = example.metadata[:no_transaction] ? :deletion : :transaction
    DatabaseCleaner.start
  end

  config.after(:each) do |example|
    DatabaseCleaner.clean
    # Deletion wipes every table, including the templates seeded before(:suite).
    seed_content_templates if example.metadata[:no_transaction]
  end
end

def seed_content_templates
  templates = [
    { key: "auth_welcome", name: "Welcome Email", subject: "Welcome to CocoScout", body: "Hello {{ recipient_name }}", category: "authentication", channel: "email" },
    { key: "auth_password_reset", name: "Password Reset", subject: "Reset", body: "Reset: {{ reset_url }}", category: "authentication", channel: "email" },
    { key: "auth_sign_in_code", name: "Sign-in code", subject: "{{code}} is your CocoScout code", body: "Code: {{code}} for {{lifetime}}", category: "auth", channel: "email" },
    { key: "auth_method_connected", name: "Apple or Google connected", subject: "{{provider}} now signs you in to CocoScout", push_body: "{{provider}} now signs you in to CocoScout.", body: "<p>Hi {{first_name}}, {{provider}} ({{provider_email}}) is connected. {{password_line}} <a href=\"{{account_url}}\">Account</a></p>", category: "auth", channel: "both" },
    { key: "auth_passkey_added", name: "Passkey added", subject: "A passkey now signs you in to CocoScout", push_body: "A passkey now signs you in to CocoScout.", body: "<p>Hi {{first_name}}, a passkey ({{passkey_name}}) was added. <a href=\"{{account_url}}\">Account</a></p>", category: "auth", channel: "both" },
    { key: "person_invitation", name: "Person Invitation", subject: "You've been invited to join {{organization_name}} on CocoScout", body: "<p>{{organization_name}} is using CocoScout. <a href=\"{{setup_url}}\">Set Up Your Account</a></p>", category: "invitations", channel: "email" },
    { key: "contract_person_added", name: "Added to a Contract", subject: "{{organization_name}} added you to a contract", body: "<p>{{organization_name}} has set you up on a contract in CocoScout. <a href=\"{{contracts_url}}\">View your contracts</a>.</p>", category: "invitations", channel: "message" },
    { key: "group_invitation", name: "Group Invitation", subject: "Group Invite", body: "Join group", category: "invitations", channel: "email" },
    { key: "team_organization_invitation", name: "Org Invitation", subject: "Team Invite", body: "Join", category: "invitations", channel: "email" },
    { key: "team_production_invitation", name: "Production Invitation", subject: "Production Invite", body: "Join", category: "invitations", channel: "email" },
    { key: "audition_invitation", name: "Audition Invitation", subject: "Audition", body: "Audition invite", category: "auditions", channel: "message" },
    { key: "audition_not_invited", name: "Not Invited", subject: "Update", body: "Thanks", category: "auditions", channel: "message" },
    { key: "audition_added_to_cast", name: "Added to Cast", subject: "Cast!", body: "You're cast", category: "casting", channel: "message" },
    { key: "audition_not_cast", name: "Not Cast", subject: "Update", body: "Thanks", category: "casting", channel: "message" },
    { key: "vacancy_invitation", name: "Vacancy Invitation", subject: "Opening", body: "Vacancy", category: "vacancies", channel: "both" },
    { key: "vacancy_created", name: "Vacancy Created", subject: "Vacancy", body: "New vacancy", category: "vacancies", channel: "both" },
    { key: "vacancy_filled", name: "Vacancy Filled", subject: "Filled", body: "Vacancy filled", category: "vacancies", channel: "both" },
    { key: "vacancy_reclaimed", name: "Vacancy Reclaimed", subject: "Reclaimed", body: "Reclaimed", category: "vacancies", channel: "both" },
    { key: "show_canceled", name: "Show Canceled", subject: "[{{production_name}}] Canceled: {{event_date}}", body: "<p>Hi {{recipient_name}}, canceled: {{event_date}}</p>", category: "shows", channel: "both" },
    { key: "show_moved", name: "Show moved (cast)", subject: "[{{production_name}}] New time: {{dates}}", body: "<p>Hi {{recipient_name}}, {{changes}}</p>", category: "shows", channel: "both" },
    { key: "shift_canceled", name: "Shift off (staff)", subject: "{{organization_name}}: {{headline}}", push_body: "{{headline}}",
      body: "<p>Hi {{recipient_name}}, {{what}}{{outcome}}: {{shifts}}</p>{{#remaining}}<p>{{remaining}}</p>{{/remaining}}", category: "shows", channel: "both" },
    { key: "shift_moved", name: "Shift moved (staff)", subject: "{{organization_name}}: {{headline}}", push_body: "{{headline}}",
      body: "<p>Hi {{recipient_name}}, {{what}}{{outcome}}: {{shifts}}</p>", category: "shows", channel: "both" },
    { key: "sign_up_confirmation", name: "Sign-Up Confirmation", subject: "Confirmed", body: "Confirmed", category: "sign_ups", channel: "message" },
    { key: "sign_up_queued", name: "Sign-Up Queued", subject: "Waitlisted", body: "Waitlisted", category: "sign_ups", channel: "message" },
    { key: "sign_up_slot_assigned", name: "Slot Assigned", subject: "Assigned", body: "Assigned", category: "sign_ups", channel: "message" },
    { key: "sign_up_slot_changed", name: "Slot Changed", subject: "Changed", body: "Changed", category: "sign_ups", channel: "message" },
    { key: "sign_up_cancelled", name: "Sign-Up Cancelled", subject: "Cancelled", body: "Cancelled", category: "sign_ups", channel: "message" },
    { key: "sign_up_registration_notification", name: "Registration Notification", subject: "New signup", body: "New signup", category: "sign_ups", channel: "message" },
    { key: "unread_digest", name: "Unread Digest", subject: "Unread messages", body: "Check inbox", category: "messaging", channel: "email" },
    { key: "group_member_added", name: "Member Added", subject: "Added", body: "Added to group", category: "groups", channel: "message" },
    { key: "audition_request_submitted", name: "Request Submitted", subject: "Received", body: "Request received", category: "auditions", channel: "message" },
    { key: "talent_left_production", name: "Talent Left", subject: "Left", body: "Talent left", category: "casting", channel: "message" },
    { key: "questionnaire_invitation", name: "Questionnaire", subject: "Questionnaire", body: "Please complete", category: "questionnaires", channel: "message" },
    { key: "cast_notification", name: "Cast Notification", subject: "Cast", body: "You're cast", category: "casting", channel: "message" },
    { key: "removed_from_cast_notification", name: "Removed from Cast", subject: "Removed", body: "Removed", category: "casting", channel: "message" },
    { key: "casting_table_notification", name: "Casting Table", subject: "Casting", body: "Casting info", category: "casting", channel: "message" },
    { key: "payment_setup_reminder", name: "Payment Reminder", subject: "Payment", body: "Set up payment", category: "payments", channel: "message" },
    { key: "payout_setup_reminder", name: "Payout Setup Reminder", subject: "You have {{amount}} ready to be paid by {{organization_name}}", body: "<p>Hi {{recipient_name}},</p><p>You have <strong>{{amount}}</strong> from {{organization_name}} ready to be paid out.</p><p><a href=\"{{setup_link}}\">Set up your payment details</a></p>", category: "payments", channel: "message" },
    { key: "payout_sent_to_payee", name: "Payout Sent — on its way (payee)",
      subject: "{{amount}} is on its way from {{organization_name}}",
      body: "<p>Hi {{recipient_name}},</p><p>{{organization_name}} just sent you {{amount}}.</p>" \
            "<p>It should reach your bank account {{expected_window}}.</p>" \
            "<p><a href=\"{{payments_url}}\">View this payment in My Payments</a></p>",
      category: "payments", channel: "both" },
    { key: "payout_sent_to_payee_first_payment", name: "Payout Sent — first payment (payee)",
      subject: "{{amount}} is on its way from {{organization_name}}",
      body: "<p>Hi {{recipient_name}},</p><p>{{organization_name}} just sent you {{amount}} — your first payment through CocoScout.</p>" \
            "<p>First payments take a bit longer than usual: our payout provider needs extra time to finish setting up your account. Expect this one {{expected_window}}.</p>" \
            "<p><a href=\"{{payments_url}}\">View this payment in My Payments</a></p>",
      category: "payments", channel: "both" },
    { key: "payout_sent_to_payee_no_bank", name: "Payout Sent — waiting on a bank account (payee)",
      subject: "{{amount}} from {{organization_name}} is waiting for you",
      body: "<p>Hi {{recipient_name}},</p><p>{{organization_name}} has {{amount}} set aside for you.</p>" \
            "<p>We can't send it yet — there's no bank account on your profile. Add one and your money will be on its way.</p>" \
            "<p><a href=\"{{setup_url}}\">Add your bank account</a></p>",
      category: "payments", channel: "both" },
    { key: "staff_onboarding_invite", name: "Staff Onboarding Invite", subject: "Welcome to {{organization_name}}", body: "Hi {{first_name}}, get set up at {{onboarding_url}}", category: "staffing", channel: "both" },
    { key: "staff_w9_request", name: "Staff W-9 Request", subject: "{{organization_name}} needs your W-9", body: "Hi {{first_name}}, fill out your W-9 at {{w9_url}}", category: "staffing", channel: "both" },
    { key: "staff_w9_reminder", name: "Staff W-9 Reminder", subject: "Reminder: {{organization_name}} needs your W-9", body: "Hi {{first_name}}, your W-9: {{w9_url}}", category: "staffing", channel: "both" },
    { key: "staff_1099_ready", name: "Staff 1099 Ready", subject: "Your {{tax_year}} 1099-NEC", body: "Hi {{first_name}}, view at {{form_1099_url}}", category: "staffing", channel: "both" },
    { key: "staff_availability_confirm_request", name: "Staff Availability Confirmation Request", subject: "Is your availability up to date for {{organization_name}}?", body: "<p>Hi {{first_name}}, check it at {{availability_url}}</p>", category: "staffing", channel: "both" },
    # Migration-owned templates still need seeding here — the cleaner truncates
    # and re-seeds from this list, so anything a job renders must be present.
    { key: "contract_signature_nudge", name: "Contract Signature Reminder",
      subject: "Reminder: your {{organization_name}} contract is waiting",
      body: "<p>Hi {{recipient_name}}, sign by {{deadline}}.</p><p><a href=\"{{sign_url}}\">Sign</a></p>",
      category: "contracts", channel: "both" },
    { key: "contract_signature_expired", name: "Contract Signature Expired",
      subject: "Your {{organization_name}} contract has expired",
      body: "<p>Hi {{recipient_name}}, the contract for {{production_name}} expired.</p>",
      category: "contracts", channel: "both" },
    { key: "bank_rules_applied", name: "Bank rules applied",
      subject: "Your bank rules dealt with {{dealt_with}} lines; {{to_deal_with}} left",
      body: "<p>Hi {{recipient_name}}, {{recorded}} recorded, {{ignored}} ignored. <a href=\"{{bank_url}}\">Books → Bank</a>.</p>",
      category: "books", channel: "message" },
    { key: "books_download_ready", name: "Books download ready",
      subject: "{{download}} is ready to download",
      body: "<p>Hi {{recipient_name}}, {{download}} for {{organization_name}} is ready: {{lines}} lines. <a href=\"{{statements_url}}\">Books → Statements</a>.</p>",
      category: "books", channel: "message" },
    { key: "bank_statement_ready", name: "Bank statement ready",
      subject: "{{statement}} is in: {{matched}} matched the books, {{to_deal_with}} to deal with",
      body: "<p>Hi {{recipient_name}}, {{lines}} lines checked: {{matched}} matched, {{suggested}} to confirm, {{to_deal_with}} to deal with. <a href=\"{{bank_url}}\">Books → Bank</a>.</p>",
      category: "books", channel: "message" },
    { key: "contract_countersigned_to_signer", name: "Contract Fully Signed (counterparty copy)",
      subject: "Signed: your {{organization_name}} contract for {{production_name}}",
      body: "<p>Hi {{recipient_name}}, signed by both of you on {{signed_on}}. A copy is attached. <a href=\"{{contracts_url}}\">Your contracts</a>.</p>",
      category: "contracts", channel: "both" },
    { key: "contract_signature_stalled_manager", name: "Contract Still Unsigned (manager)",
      subject: "{{contractor_name}} hasn't signed yet",
      body: "<p>{{contractor_name}} — {{production_name}} not signed. They have until {{deadline}}.</p><p><a href=\"{{contract_url}}\">Open</a></p>",
      category: "contracts", channel: "message" },
    { key: "contract_signature_expired_manager", name: "Contract Signature Expired (manager)",
      subject: "{{contractor_name}}'s contract expired without being signed",
      body: "<p>{{contractor_name}} — {{production_name}} expired on {{deadline}}.</p><p><a href=\"{{contract_url}}\">Open</a></p>",
      category: "contracts", channel: "message" },
    { key: "payout_returned_manager", name: "Payout Returned (manager)",
      subject: "{{amount}} to {{payee_name}} came back",
      body: "<p>{{amount}} to {{payee_name}} was returned.</p><p><a href=\"{{payout_run_url}}\">View</a></p>",
      category: "payments", channel: "message" },
    { key: "payout_returned_to_payee", name: "Payout Returned (payee)",
      subject: "We couldn't get {{amount}} into your bank account",
      body: "<p>Hi {{recipient_name}}, {{organization_name}} sent {{amount}} but it came back.</p><p><a href=\"{{setup_url}}\">Check details</a></p>",
      category: "payments", channel: "both" },
    { key: "payout_funding_failed", name: "Payout Funding Failed",
      subject: "The debit for your {{total}} payout run didn't go through",
      body: "<p>The debit for {{total}} to {{people_count}} was declined.</p><p><a href=\"{{payout_run_url}}\">View</a></p>",
      category: "payments", channel: "both" },
    # The payout run's lifecycle notices to the organization's chosen people
    # (spec/fixtures/migrations/20261027100100_add_payout_run_lifecycle_templates.rb).
    { key: "payout_run_submitted", name: "Payout Run Submitted",
      subject: "Payout run submitted{{#funded}} and funded{{/funded}} — {{total}} to {{people_count}}",
      body: "<p>Hi {{recipient_name}},</p><p>A {{run_kind}} run was submitted{{#funded}} and funded{{/funded}}: {{total}} to {{people_count}}.</p>" \
            "{{payee_lines}}<p>Expected {{expected_window}}</p><p><a href=\"{{payout_run_url}}\">View the payout run</a></p>",
      category: "payments", channel: "both" },
    { key: "payout_run_submitted_from_balance", name: "Payout Run Submitted, Paid From Balance",
      subject: "Payout run submitted: {{paid_count}} paid from your balance",
      body: "<p>{{paid_count}} ({{paid_total}}) paid now.{{#waiting_on_balance}} {{waiting_count}} wait until {{bank_date}}.{{/waiting_on_balance}}" \
            "{{#waiting_on_bank}} {{waiting_count}} wait on the bank.{{/waiting_on_bank}}</p><p><a href=\"{{payout_run_url}}\">View</a></p>",
      category: "payments", channel: "both" },
    { key: "payout_rest_funding_failed", name: "Payout Rest Funding Failed",
      subject: "The bank debit for the rest of your payout run didn't go through",
      body: "<p>{{paid_count}} stay paid; {{waiting_count}} ({{waiting_total}}) wait.</p><p><a href=\"{{payout_run_url}}\">View</a></p>",
      category: "payments", channel: "both" },
    { key: "payout_run_more_paid", name: "Payout Run, More Paid From Balance",
      subject: "{{paid_count}} paid from your CocoScout balance",
      body: "<p>Paid {{paid_names}} ({{paid_total}}).</p><p>{{next_words}}</p><p><a href=\"{{payout_run_url}}\">View</a></p>",
      category: "payments", channel: "message" },
    { key: "payout_run_funded", name: "Payout Run Funded",
      subject: "Your {{total}} payout run is funded — payments are going out",
      body: "<p>Expected {{expected_window}}</p><p><a href=\"{{payout_run_url}}\">View</a></p>",
      category: "payments", channel: "both" },
    { key: "payout_run_completed", name: "Payout Run Completed",
      subject: "Everyone's paid: {{people_count}}, {{total}}",
      body: "<p>Done on {{payday}}.</p><p><a href=\"{{payout_run_url}}\">View</a></p>",
      category: "payments", channel: "both" },
    { key: "payout_run_partly_paid", name: "Payout Run Partly Paid",
      subject: "{{paid_count}} paid, {{waiting_count}} waiting on bank details",
      body: "<p>Paid {{paid_total}}. Waiting: {{waiting_names}} ({{waiting_total}}).</p><p><a href=\"{{payout_run_url}}\">View</a></p>",
      category: "payments", channel: "both" },
    { key: "payout_auto_retry_paid", name: "Payout Auto-Retry Paid",
      subject: "{{total}} paid automatically on your payout run",
      body: "<p>{{people}} connected a bank, so we sent {{total}}.</p><p><a href=\"{{payout_run_url}}\">View</a></p>",
      category: "payments", channel: "message" },
    { key: "shift_declined_manager", name: "Shift can't make it (manager alert)",
      subject: "{{person_name}} can't make a shift",
      body: "<p>{{person_name}} can't make their <strong>{{role_name}}</strong> shift on <strong>{{shift_time}}</strong>.</p>" \
            "{{#decline_reason}}<p>Their note: “{{decline_reason}}”</p>{{/decline_reason}}" \
            "{{#vacancy_url}}<p><a href=\"{{vacancy_url}}\">Find someone to cover it</a></p>{{/vacancy_url}}" \
            "<p><a href=\"{{scheduling_url}}\">View that day in Staffing Scheduling</a></p>",
      category: "staffing", channel: "both" },
    { key: "shift_vacancy_invitation", name: "Shift cover invitation", subject: "Can you cover a {{role_name}} shift on {{shift_date}}?",
      body: "<p>Hi {{recipient_name}}, {{organization_name}} needs someone on {{role_name}}: {{shift_info}}.</p><p><a href=\"{{claim_url}}\">Claim this shift</a></p>",
      category: "staffing", channel: "both" },
    { key: "shift_vacancy_filled", name: "Shift covered", subject: "{{covering_subject}}", push_body: "{{covering_subject}}",
      body: "<p>{{covering_words}}</p><p><a href=\"{{link_url}}\">{{link_text}}</a></p>",
      category: "staffing", channel: "both" },
    { key: "shift_vacancy_covered_invitee", name: "Shift covered (others invited)", subject: "The {{role_name}} shift on {{shift_date}} has been covered", push_body: "The {{role_name}} shift on {{shift_date}} has been covered",
      body: "<p>Hi {{recipient_name}}, the <strong>{{role_name}}</strong> shift on <strong>{{shift_time}}</strong> that {{organization_name}} invited you to cover has been covered and is no longer available.</p><p>There's nothing you need to do.</p>",
      category: "staffing", channel: "message" },
    { key: "shift_claim_confirmed", name: "Cover shift claimed (staff)", subject: "You've got the {{role_label}} shift on {{shift_day}}",
      push_body: "You've got the {{role_label}} shift, {{shift_date_short}}: {{shift_hours}}",
      body: "<p>Hi {{recipient_name}}, {{role_label}}, {{shift_day}}, {{shift_hours}}{{#location_name}} at {{location_name}}{{/location_name}} is yours. Thanks for covering for {{vacated_by_name}}.</p>{{#shows_line}}<p>{{shows_line}}</p>{{/shows_line}}<p><a href=\"{{shift_url}}\">See this shift</a></p>",
      category: "staffing", channel: "both" },
    { key: "shift_vacancy_reclaimed", name: "Shift can make it after all", subject: "{{person_name}} can make their {{role_name}} shift after all",
      body: "<p>{{person_name}} is back on their {{role_name}} shift on {{shift_time}}.</p><p><a href=\"{{vacancy_url}}\">See the shift</a></p>",
      category: "staffing", channel: "both" },
    { key: "staff_schedule_notification", name: "Staff Schedule Notification", subject: "Your work schedule — week of {{week_label}}",
      push_body: "Your shifts for the week of {{week_label}} are set · {{shift_count_words}}",
      body: "<p>{{intro}}</p>{{#shifts_list}}<ul>{{shifts_list}}</ul>{{/shifts_list}}{{#removals_list}}<p><strong>No longer scheduled:</strong></p><ul>{{removals_list}}</ul>{{/removals_list}}<p>If you can't make one, say so on <a href=\"{{my_shifts_link}}\">My Shifts</a> so the team can sort out cover.</p>", category: "shows", channel: "both" },
    { key: "staff_shift_reminder", name: "Shift reminder (staff)", subject: "Tomorrow: {{headline}}", push_body: "Tomorrow: {{headline}}",
      body: "<p>Hi {{recipient_name}}, a reminder for tomorrow, {{shift_day}}, at {{organization_name}}:</p><ul>{{shifts_list}}</ul><p><a href=\"{{shift_url}}\">See this shift</a></p><p>If something's come up, say so on My Shifts so the team can sort out cover.</p>",
      category: "shows", channel: "both" },
    { key: "staff_hours_approved", name: "Hours approved (staff)", subject: "Hours approved: {{hours_words}}{{#amount}} · {{amount}}{{/amount}}",
      push_body: "{{organization_name}} approved {{hours_words}}{{#amount}} · {{amount}}{{/amount}}",
      body: "<p>Hi {{recipient_name}}, {{organization_name}} approved your hours:</p><ul>{{entries_list}}</ul><p>{{next_line}}</p><p><a href=\"{{my_payments_link}}\">See your pay</a></p>",
      category: "shows", channel: "message" },
    { key: "staff_shift_added", name: "Shift added (staff)", subject: "New shift: {{role_label}}, {{shift_day}}",
      push_body: "New shift: {{role_label}}, {{shift_date_short}}, {{shift_hours}}{{#location_name}} at {{location_name}}{{/location_name}}",
      body: "<p>Hi {{recipient_name}}, {{organization_name}} put you on {{role_label}}, {{shift_day}}, {{shift_hours}}{{#location_name}} at {{location_name}}{{/location_name}}.</p>{{#shows_line}}<p>{{shows_line}}</p>{{/shows_line}}<p><a href=\"{{shift_url}}\">See this shift</a></p><p>If you can't make it, say so on My Shifts so the team can sort out cover.</p>",
      category: "shows", channel: "both" },
    { key: "staff_shift_changed", name: "Shift changed (staff)", subject: "{{change_title}}", push_body: "{{change_title}}",
      body: "<p>Hi {{recipient_name}}, {{role_label}}, {{shift_day}}{{#location_name}} at {{location_name}}{{/location_name}}:</p>{{changes_list}}<p><a href=\"{{shift_url}}\">See this shift</a></p>",
      category: "shows", channel: "both" },
    { key: "staff_shift_removed", name: "No longer scheduled (staff)", subject: "No longer scheduled: {{role_label}}, {{shift_day}}, {{start_time}}",
      push_body: "No longer scheduled: {{role_label}}, {{shift_date_short}}, {{start_time}}.{{#remaining_line}} {{remaining_line}}{{/remaining_line}}",
      body: "<p>Hi {{recipient_name}}, your {{role_label}} shift on {{shift_day}}, {{shift_hours}}{{#location_name}} at {{location_name}}{{/location_name}} has come off the schedule at {{organization_name}}{{#day_back}}, so you have that {{day_back}} back{{/day_back}}.</p>{{#remaining_list}}<p><strong>Still on your schedule that day</strong></p><ul>{{remaining_list}}</ul>{{/remaining_list}}{{#rest_list}}<p><strong>The rest of your week</strong></p><ul>{{rest_list}}</ul>{{/rest_list}}<p><a href=\"{{my_shifts_link}}\">See your shifts</a></p>",
      category: "shows", channel: "both" },
    { key: "staff_schedule_changes", name: "Several shift changes (staff)", subject: "Changes to your shifts, week of {{week_label}}",
      push_body: "{{count_words}} to your shifts, week of {{week_label}}: {{summary}}",
      body: "<p>{{intro}}</p>{{sections}}<p><a href=\"{{my_shifts_link}}\">See your shifts</a></p>",
      category: "shows", channel: "both" },
    { key: "course_registration_confirmed", name: "Course Registration Confirmed", subject: "You're registered for {{course_title}}!", body: "Hi {{recipient_name}}, your registration for {{course_title}} is confirmed.", category: "courses", channel: "both" },
    { key: "course_registration_producer_notification", name: "Course Registration Producer Notification", subject: "New registration for {{course_title}}", body: "{{registrant_name}} has registered for {{course_title}}.", category: "courses", channel: "message" },
    { key: "ticket_order_confirmation", name: "Ticket Order Confirmation", subject: "Your tickets for {{show_title}}",
      body: "<p>Hi {{first_name}}, you're going to {{show_title}} on {{show_date}}. Here {{ticket_count_verb}} your {{ticket_count}}. Order {{order_code}}: <a href=\"{{order_url}}\">View</a></p>",
      category: "ticketing", channel: "email" },
    { key: "ticket_order_refunded", name: "Ticket Order Refunded", subject: "Your refund from {{organization_name}}",
      body: "<p>Hi {{first_name}}, {{organization_name}} refunded {{refund_amount}} for {{ticket_count}} to {{show_title}}. Order {{order_code}}</p>",
      category: "ticketing", channel: "email" },
    { key: "ticket_event_canceled", name: "Ticketed Show Canceled", subject: "{{show_title}} on {{show_date}} is canceled",
      body: "<p>Hi {{first_name}}, {{show_title}} on {{show_date}} is canceled. We've refunded {{refund_amount}} for your {{ticket_count}}.</p>",
      category: "ticketing", channel: "email" },
    { key: "course_cancelled_registrant", name: "Course Cancelled", subject: "{{course_title}} has been cancelled",
      body: "<p>Hi {{recipient_name}}, {{course_title}} with {{organization_name}} has been cancelled.</p>{{#refund_amount}}<p>Your {{refund_amount}} has been refunded.</p>{{/refund_amount}}",
      category: "courses", channel: "both" }
  ]

  templates.each do |attrs|
    ContentTemplate.find_or_create_by!(key: attrs[:key]) do |t|
      t.name = attrs[:name]
      t.subject = attrs[:subject]
      t.body = attrs[:body]
      t.category = attrs[:category]
      t.channel = attrs[:channel]
      t.push_body = attrs[:push_body] if t.has_attribute?(:push_body)
      t.active = true
    end
  end

  # Ticketing's emails: the real words (TicketingTemplates), over the stubs above.
  TicketingTemplates.ensure!(overwrite: true)
  CourseTemplates.ensure!(overwrite: true)
  PlatformTemplates.ensure!(overwrite: true)
  StipendTemplates.ensure!(overwrite: true)
  ContractPeopleTemplates.ensure!(overwrite: true)
  TapToPayTemplates.ensure!(overwrite: true)
  FollowerTemplates.ensure!(overwrite: true)
  ScoutingReportTemplates.ensure!(overwrite: true)
  InvoiceTemplates.ensure!(overwrite: true)
  BooksTemplates.ensure!(overwrite: true)
  SuperadminTemplates.ensure!(overwrite: true)
  ContractDateRequestTemplates.ensure!(overwrite: true)
  ContractDateNotices.ensure!(overwrite: true)
  WebsiteFormTemplates.ensure!(overwrite: true)
  ContractConnectionTemplates.ensure!(overwrite: true)
  CompRequestTemplates.ensure!(overwrite: true)
  VacancyTemplates.ensure!(overwrite: true)
  DateChangeTemplates.ensure!(overwrite: true)
  SalesTaxTemplates.ensure!(overwrite: true)
end
