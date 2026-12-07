# frozen_string_literal: true

# After a course registration is confirmed on its sign-up page (Newsletters,
# step 1, item 7): records the course on the organization's follower
# (FollowerSource "course", what "people who took ..." reads) and adds them
# to each list they ticked. The same rules as a ticket buyer
# (FollowTicketBuyerJob): someone who unsubscribed, bounced, or complained is
# never put back, and someone who ticked nothing has the course recorded
# but joins no list, so nothing is ever sent to them. A student someone
# added by hand was asked nothing and is left alone.
class FollowCourseStudentJob < ApplicationJob
  queue_as :default

  def perform(registration_id)
    registration = CourseRegistration.includes(:person, :user, course_offering: :production).find_by(id: registration_id)
    return unless registration&.confirmed? && registration.channel == "online"

    offering = registration.course_offering
    organization = offering.production.organization
    return unless organization

    email = registration.user&.email_address.presence || registration.person&.email
    return unless email.to_s.match?(URI::MailTo::EMAIL_REGEXP)

    list_ids = Array(registration.follow_list_ids).map(&:to_i)
    follower = Follower.for!(organization, email, name: registration.person&.name, consented: list_ids.any?)
    unless follower.follower_sources.exists?(course_registration_id: registration.id)
      follower.follower_sources.create!(kind: "course", production_id: offering.production_id, show_id: offering.sessions.first&.id,
                                        course_registration_id: registration.id, occurred_at: registration.paid_at || Time.current)
    end
    return unless follower.subscribed?

    # Someone new who ticked a box gets the organization's welcome email (FollowerWelcome).
    FollowerWelcome.joining(follower) do
      organization.mailing_lists.active.where(id: list_ids).each { |list| list.mailing_list_memberships.find_or_create_by!(follower: follower) }
    end
  rescue ActiveRecord::RecordNotUnique
    nil
  end
end
