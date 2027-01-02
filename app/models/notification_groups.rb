# frozen_string_literal: true

# The few groups a person sets Push and Email for (Account settings →
# Notifications). The Notifications list always shows everything.
#
# live: whether anything sends into the group yet (every area since
# 2026-10-20; V1.1 plan §9). A group's Push switch only shows when it's live,
# so no switch promises what nothing does.
# email: :person (the person's own switch), :plan (the organization picks, by
# plan: Ticketing settings → Notifications, Tim 2026-10-20), :always (it
# always goes: it carries a link they need) or nil (no email).
# legacy_email: the older preference keys this group's Email switch stands
# for, so emails that read them keep honoring the person's choice.
module NotificationGroups
  Group = Data.define(:key, :label, :description, :section, :push_default, :email, :email_default, :live, :legacy_email, :area) do
    def ticketing? = section == :ticketing
  end

  ALL = [
    Group.new("casting", "Casting and vacancies", "You're cast, a show changes, someone needs cover.", :yours, true, :person, true, true, %w[vacancy_invitations vacancy_notifications], "Casting"),
    Group.new("signups", "Sign-ups and auditions", "Spots, results, invitations to audition, reminders before a deadline.", :yours, true, :person, true, true, %w[audition_invitations], "Sign-ups"),
    Group.new("invitations", "Invitations", "To join a production team, or to answer a questionnaire.", :yours, true, :person, true, true, %w[group_invitations], nil),
    Group.new("pay", "Pay and payouts", "Your pay on its way or sent back; for managers, payout runs that bounce, come back, or pay by themselves, and 1099s to send and file.", :yours, true, :person, true, true, [], "Pay"),
    # Email always goes for contracts: it carries the signing link or the signed copy.
    Group.new("contracts", "Contracts", "Requests and reminders to sign, signed and countersigned, and ones that stall or expire.", :yours, true, :always, true, true, [], "Contracts"),
    # Push on by default, as for Casting (Tim, 2026-11-07): a shift notice
    # is the kind people want on their phone.
    Group.new("shifts", "Shifts and hours", "Shifts assigned, changed, or taken off; cover shifts; onboarding steps.", :yours, true, :person, true, true, [], "Shifts"),
    Group.new("courses", "Courses", "Registrations, cancellations, and session reminders.", :yours, false, :person, true, true, [], "Courses"),
    # A production's images and details (Tim, 2026-11-19): requested from
    # someone on a contract, or arriving from outside for a manager. Push and
    # the list; the request itself is an email of its own.
    Group.new("visual_assets", "Images and details", "A production's images and details requested from you, or arriving for a production you manage.", :yours, true, nil, false, true, [], nil),
    # The Contact button on a public profile (ProfileInquiryDelivery; Tim,
    # 2026-12-15). It may be work, so it emails as well.
    Group.new("profile", "Your public profile", "Someone writes to you with the Contact button.", :yours, true, :person, true, true, [], nil),
    # What's new (WhatsNewNotifyJob; Tim, 2026-12-15): an item its writer
    # chose to notify people about. Push and the list, never an email.
    Group.new("whats_new", "What's new in CocoScout", "Now and then, something new you can use.", :yours, true, nil, false, true, [], nil),
    Group.new("books", "Books and bank", "An invoice paid on its page, a bank statement matched to the books, a download that's ready, or one of those that didn't finish.", :yours, true, :person, true, true, [], "Books"),
    Group.new("ticketing_sales", "Sales as they happen", "Each online sale, door sale, comp, and pass.", :ticketing, true, :plan, false, true, [], "Ticketing"),
    Group.new("ticketing_reports", "Reports", "Daily summary, show day, after the show.", :ticketing, false, :plan, false, true, [], "Ticketing"),
    Group.new("ticketing_milestones", "Milestones", "Sales opened, almost sold out, sold out.", :ticketing, true, :plan, false, true, [], "Ticketing"),
    Group.new("ticketing_money", "Money", "Refunds, disputes, withdrawals, canceled shows, sales tax returns coming due, and missed payments on a season or pass.", :ticketing, true, :plan, false, true, [], "Ticketing"),
    # CocoScout's superadmins only (SuperadminNotices; Tim, 2026-11-14: "I
    # get no notification when someone signs up for Pro"): a new organization,
    # and an organization starting to pay for Pro. Push and the list, never an
    # email. Only a superadmin sees its switch (Account settings).
    # A new way into the account (SignIn::Connect; Tim, 2026-11-22): Apple or
    # Google connected. Its email always goes on its own, so no switch for it.
    Group.new("account", "Your account", "Apple or Google connected as a way to sign in.", :yours, true, nil, false, true, [], nil),
    # The API (plan: ~/.claude/plans/cocoscout-api.md): a webhook that kept
    # failing and was turned off, to whoever made it.
    # A contract's mailing list (ContractMailingLists; Newsletters, step 1):
    # the box offered, its words changed, a switch thrown, followers reached.
    # Push and the list, never an email.
    Group.new("followers", "Newsletters and followers", "Your mailing list offered at another organization's checkout, its words changed, and followers reached.", :yours, true, nil, false, true, [], nil),
    Group.new("integrations", "Connected tools and the API", "A webhook that kept failing and was turned off.", :yours, true, nil, false, true, [], nil),
    # The Scouting Report (newsletters plan, step 5): "a new issue is out",
    # to the people who run organizations. Its switches are a card of their
    # own in Account settings ("From CocoScout"), where its email is stopped
    # and started too (users.scouting_report_stopped_at), so it is in no
    # section the general list draws.
    Group.new("scouting_report", "The Scouting Report", "News from CocoScout about new features.", :cocoscout, true, nil, false, true, [], nil),
    Group.new("platform", "New organizations and Pro", "An organization made, and an organization starting to pay for Pro. Superadmins only.", :platform, true, nil, false, true, [], nil)
  ].freeze

  # The automated notices that became Notifications (V1.1 plan §9), by their
  # ContentTemplate key: MessageService.create_message turns a system message
  # with one of these keys into a Notification for each recipient. Every
  # email still goes; message-only notices reach email through the unread
  # digest, as they did. Areas that send Notifier.deliver or
  # ContentTemplateService.deliver(notification:) themselves aren't listed.
  TEMPLATES = {
    # Casting and vacancies
    "casting_table_notification" => "casting", "availability_requested" => "casting", "availability_reminder" => "casting", "guest_show_placed" => "casting", "show_canceled" => "casting", "show_moved" => "casting",
    "show_back_on" => "casting", "show_new_place" => "casting", "date_change_role_opened" => "casting", "date_change_cover_not_needed" => "casting",
    "vacancy_created" => "casting", "vacancy_created_several" => "casting",
    "vacancy_filled" => "casting", "vacancy_filled_several" => "casting", "vacancy_reclaimed" => "casting",
    "vacancy_invitation" => "casting", "vacancy_invitation_several" => "casting", "vacancy_invitation_together" => "casting",
    "request_agreement_signature" => "casting",
    "talent_left_production" => "casting",
    # Sign-ups and auditions
    "sign_up_confirmation" => "signups", "sign_up_queued" => "signups", "sign_up_slot_assigned" => "signups",
    "sign_up_slot_changed" => "signups", "sign_up_cancelled" => "signups",
    "sign_up_registration_notification" => "signups", "audition_request_submitted" => "signups",
    "audition_request_received" => "signups",
    # Courses
    "course_registration_confirmed" => "courses", "course_registration_producer_notification" => "courses",
    "course_cancelled_registrant" => "courses", "course_waitlist_team" => "courses", "course_request_team" => "courses",
    # Shifts and hours
    "shift_declined_manager" => "shifts", "shift_vacancy_invitation" => "shifts",
    "shift_vacancy_filled" => "shifts", "shift_vacancy_reclaimed" => "shifts",
    "shift_vacancy_covered_invitee" => "shifts",
    "shift_canceled" => "shifts", "shift_moved" => "shifts", "shift_back_on" => "shifts", "shift_new_place" => "shifts", "date_change_shift_opened" => "shifts",
    "staff_shift_added" => "shifts", "staff_shift_changed" => "shifts", "staff_shift_removed" => "shifts",
    "shift_claim_confirmed" => "shifts", "staff_shift_reminder" => "shifts",
    "staff_hours_approved" => "pay",
    "stipend_started" => "pay",
    "stipend_report_requested" => "pay",
    "stipend_report_reminder" => "pay",
    "stipend_report_sent" => "pay",
    "stipend_report_returned" => "pay",
    "stipend_payments_on_run" => "pay",
    # Pay and Contracts, from senders that still go through messages
    "profile_inquiry" => "profile",
    "staff_1099_ready" => "pay", "contract_person_added" => "contracts", "date_change_contract_moved" => "contracts",
    # A receipt for a contract payment (InvoiceDelivery#send_receipt!): its
    # email goes as before; in the app it is a notification, never a message
    # (Tim, 2026-11-24).
    "contract_payment_receipt" => "contracts",
    # Ticketing: the Tap to Pay launch (TapToPayLaunch), to everyone who can sell at a door that has it
    "tap_to_pay_launch_message" => "ticketing_milestones",
    # The Mics queue (Mics::NotificationService), to the hub's captains or,
    # with none, CocoScout's superadmins: automated, so a notification and
    # never a message (Tim, 2026-11-24). No group of its own; a captain has
    # no switch for it.
    "mic_submission_filed" => "platform", "mic_claim_filed" => "platform",
    "mic_challenge_filed" => "platform", "mic_suggestion_filed" => "platform"
  }.freeze
  # Notices a manager can write or edit before sending (V1.1 plan §9,
  # option 3, Tim 2026-10-20): always a Notification, and also a Message
  # from the manager when they changed the words or added a note
  # (ManagerWords; the sender passes custom_words:). One push, one email.
  VOICED = {
    "cast_notification" => "casting", "removed_from_cast_notification" => "casting",
    "audition_added_to_cast" => "signups", "audition_not_cast" => "signups",
    "audition_invitation" => "signups", "audition_not_invited" => "signups",
    "audition_decision" => "signups", "audition_session_invitation" => "signups",
    "staff_schedule_notification" => "shifts", "staff_schedule_changes" => "shifts", "staff_onboarding_invite" => "shifts",
    "staff_availability_confirm_request" => "shifts",
    "staff_w9_request" => "pay", "staff_w9_reminder" => "pay",
    "performer_w9_request" => "pay", "performer_w9_reminder" => "pay",
    "payout_setup_reminder" => "pay", "payment_setup_reminder" => "pay",
    "questionnaire_invitation" => "invitations",
    "contract_invoice" => "contracts", "contract_invoice_reminder" => "contracts"
  }.freeze

  # Fewer emails (Tim, 2026-11-09: "remove as many emails as possible for
  # cost reasons. Then move as much to notifications as possible"). A notice
  # in TEMPLATES or VOICED is a notification first. Whether it also emails
  # is email?: someone with no account always gets the email, since it is
  # all they have; someone with an account gets one only for the notices
  # below, and then only while their Email switch for the group is on.
  #
  # EMAILS_TOO: an email goes at once as well as the notification. A show
  # canceled or moved, being asked to cover, and everything about a
  # person's own shifts: the week's schedule, a new shift, a change, one
  # taken off, canceled or moved, and a cover shift they claimed. Not the
  # day-before reminder: it tells them nothing new, so it is a notification
  # only (Tim, 2026-11-10; StaffShiftRemindersJob). The shift ones were cut for an afternoon and put
  # back (Tim, 2026-11-09: "stuff related to shifts ... should all be
  # emails. We might have been a little overzealous"): with almost nobody
  # on the app yet, a missed shift notice is a missed shift.
  EMAILS_TOO = %w[show_canceled show_moved show_back_on show_new_place date_change_role_opened
                  shift_back_on shift_new_place date_change_shift_opened
                  vacancy_invitation vacancy_invitation_several vacancy_invitation_together shift_vacancy_invitation
                  shift_canceled shift_moved staff_shift_changed staff_shift_removed
                  staff_shift_added staff_schedule_notification staff_schedule_changes shift_claim_confirmed
                  profile_inquiry].freeze
  # EMAIL_AS_BEFORE: the email is the point, whatever the switch says. A tax
  # form's availability has to be told by mail or email; an onboarding
  # invitation and an invoice carry a link to someone who may have no
  # account; a canceled course goes to its students. The W-9 and
  # availability requests are a manager's own send, drafted as an email on
  # their page; they stay as they are until those pages change.
  EMAIL_AS_BEFORE = %w[staff_1099_ready staff_onboarding_invite contract_invoice contract_invoice_reminder course_cancelled_registrant course_registration_confirmed
                       staff_w9_request staff_w9_reminder staff_availability_confirm_request
                       performer_w9_request performer_w9_reminder].freeze

  # Notices whose words are the news and whose link goes to a page that
  # doesn't repeat them (Tim, 2026-11-09, on Hours approved: "all this detail
  # in the message but then none in the notification"). A tap opens the
  # notice's own page, where the words and the link both are, instead of
  # following the link. A shift notice isn't one: its link is the shift.
  OPENS_ITS_WORDS = %w[staff_hours_approved books_check_mismatch contract_dates_changed profile_inquiry].freeze

  # TicketingNotifications::KINDS' groups, to these.
  TICKETING = {
    "Sales as they happen" => "ticketing_sales",
    "Reports" => "ticketing_reports",
    "Milestones" => "ticketing_milestones",
    "Money" => "ticketing_money"
  }.freeze

  module_function

  def keys = ALL.map(&:key)

  # The groups this person sets switches for in Account settings: their own,
  # and CocoScout's for a superadmin.
  def for_settings(user) = ALL.select { |g| g.section == :yours || (g.section == :platform && user&.superadmin?) }

  def find(key) = ALL.find { |g| g.key == key.to_s } || raise(ArgumentError, "No notification group #{key}")

  def for_ticketing_kind(kind_key)
    kind = TicketingNotifications::KINDS.find { |k| k.key == kind_key.to_s } || raise(ArgumentError, "No ticketing kind #{kind_key}")
    find(TICKETING.fetch(kind.group))
  end

  def category_for_template(template_key) = TEMPLATES[template_key.to_s]

  def voiced_category(template_key) = VOICED[template_key.to_s]

  def opens_its_words?(template_key) = OPENS_ITS_WORDS.include?(template_key.to_s)

  # Whether this notice's email goes to this person (a Person or a User).
  # A template that isn't a notification is none of this rule's business.
  def email?(template_key, person)
    key = template_key.to_s
    category = category_for_template(key) || voiced_category(key)
    return true if category.nil? || EMAIL_AS_BEFORE.include?(key)

    user = person.is_a?(User) ? person : (person.user if person.respond_to?(:user))
    return true if user.nil?
    return false unless EMAILS_TOO.include?(key)

    user.notification_email?(category)
  end

  # The list's filters: the areas that have something in them.
  def areas = ALL.select(&:live).map(&:area).compact.uniq
end
