# frozen_string_literal: true

# Every few minutes (recurring.yml): a run whose registration closing time
# has passed closes itself, and the waitlists move along (CourseWaitlist.sweep!:
# an offer that ran out passes to the next person in line, and a seat that
# came back is offered). Also run for one course run when a registration
# of its leaves (CourseRegistration).
class CourseWaitlistJob < ApplicationJob
  queue_as :default

  def perform(offering_id = nil)
    if offering_id
      offering = CourseOffering.find_by(id: offering_id)
      return CourseWaitlist.sweep!(offering) if offering
    end

    CourseOffering.where(status: "open").where("closes_at < ?", Time.current).find_each do |offering|
      offering.update!(status: :closed)
      Rails.logger.info "[CourseWaitlistJob] Closed registration for run #{offering.id} (#{offering.title}): its closing time passed"
    end
    # Holds that ran out free their seats before the lines move.
    CourseRegistration.stale.update_all(status: "expired", updated_at: Time.current)
    CourseWaitlist.sweep!
  end
end
