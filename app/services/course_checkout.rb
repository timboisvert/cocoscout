# frozen_string_literal: true

# Registering for a course, the way tickets are bought: a pending
# registration holds the spot for ten minutes while the student pays on our
# own page (My::CourseCheckoutsController), then CourseCheckoutSettlement
# confirms it. Students keep an account, so the hold belongs to a person.
class CourseCheckout
  class Error < StandardError; end

  HOLD = CourseRegistration::HOLD

  # One live hold per person and course: coming back reuses it (repriced if
  # the early-bird deadline passed meanwhile).
  def self.start!(offering:, user:)
    person = user&.person
    raise Error, "Finish setting up your profile first." unless person
    raise Error, "You're already registered for this course." if offering.course_registrations.confirmed.exists?(person: person)

    offering.with_lock do
      held = offering.course_registrations.holding.find_by(person: person)
      return reprice!(held) if held

      raise Error, offering.registration_closed_reason unless offering.accepting_registrations?

      offering.course_registrations.create!(
        person: person, user: user, status: "pending", registered_at: Time.current, expires_at: HOLD.from_now,
        currency: offering.currency.presence || "usd", **CoursePricing.quote(offering).attributes
      )
    end
  end

  # A hold someone comes back to is quoted again: the price, the tax, and
  # the fees as they are now.
  def self.reprice!(registration)
    registration.assign_attributes(CoursePricing.quote(registration.course_offering).attributes)
    registration.save! if registration.changed?
    registration
  end
end
