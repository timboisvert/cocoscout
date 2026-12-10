# frozen_string_literal: true

require "rails_helper"

# An email that gives someone a date of their own carries one line at its
# foot offering Sync my calendar (Tim, 2026-12-10: "Add, then merge"). Each
# mailer that sends such an email is here, with one that must not carry it.
RSpec.describe "The Sync my calendar line at the foot of date emails", type: :mailer do
  let(:org) { create(:organization, :pro, name: "Stars & Garters") }
  let(:production) { create(:production, organization: org, name: "Rising Stars") }
  let(:user) { create(:user) }
  let(:person) { create(:person, user: user, email: user.email_address) }

  def html(mail) = (mail.html_part || mail).body.decoded
  def line = include("Get every CocoScout date on your own calendar", "/my/calendar-sync")

  it "is on a moved date's notice and a new shift's, and not on a canceled date's" do
    moved = ShowChangeMailer.with(organization_id: org.id, template_key: "show_moved").notice(person, production, "<p>It moved.</p>", "Moved")
    shift = StaffingNoticeMailer.with(organization_id: org.id, template_key: "staff_shift_added").notice(person, nil, "<p>A shift.</p>", "A shift")
    canceled = ShowChangeMailer.with(organization_id: org.id, template_key: "show_canceled").notice(person, production, "<p>It's off.</p>", "Canceled")

    expect(html(moved)).to line
    expect(html(shift)).to line
    expect(html(canceled)).not_to include("your own calendar")
  end

  it "is on an audition invitation and on being cast from an audition" do
    expect(html(Manage::AuditionMailer.invitation_notification(person, production, "You're invited."))).to line
    expect(html(Manage::AuditionMailer.casting_notification(person, production, "You're cast."))).to line
  end

  it "is on the unread-messages email when one of the unread is a cast or sign-up notice, and only then" do
    cast = create(:message, organization: org, template_key: "cast_notification", subject: "You've been cast")
    hello = create(:message, organization: org, subject: "Hello")

    with_date = MessageNotificationMailer.unread_digest(user: user, unread_threads: [ { message: cast, unread_count: 1 } ])
    without = MessageNotificationMailer.unread_digest(user: user, unread_threads: [ { message: hello, unread_count: 1 } ])

    expect(html(with_date)).to line
    expect(html(without)).not_to include("your own calendar")

    notice = Notifier.deliver_rendered(user: user, category: "signups", kind: "sign_up_slot_assigned", subject: "Your slot", body: "<p>7:30.</p>", organization: org, push: false)
    expect(html(MessageNotificationMailer.unread_digest(user: user, unread_threads: [], notifications: [ notice ]))).to line
  end

  it "is on a request to cover a role and a request to cover a shift" do
    role_invitation = create(:role_vacancy_invitation, role_vacancy: create(:role_vacancy), person: person)
    expect(html(VacancyInvitationMailer.invitation_email(role_invitation))).to line

    shift = create(:shift, organization: org, house_role: create(:house_role, organization: org, name: "Bar"),
                           starts_at: 1.week.from_now.change(hour: 19), ends_at: 1.week.from_now.change(hour: 23))
    vacancy = shift.shift_assignments.create!(person: create(:person), position: 1).tap(&:decline!).active_vacancy
    expect(html(ShiftVacancyInvitationMailer.invitation_email(vacancy.invitations.create!(person: person)))).to line
  end

  it "is on a course's confirmation and session reminder, and not on its refund" do
    course = create(:production, organization: org, name: "Improv 101", production_type: "course")
    offering = create(:course_offering, production: course, title: "Improv 101")
    session = create(:show, production: course, course_offering: offering, event_type: "class", date_and_time: 1.week.from_now)
    registration = create(:course_registration, course_offering: offering, person: person, user: user)

    expect(html(CourseRegistrationMailer.confirmation(registration))).to line
    expect(html(CourseRegistrationMailer.reminder(registration, session))).to line
    expect(html(CourseRegistrationMailer.refunded(registration))).not_to include("your own calendar")
  end
end
