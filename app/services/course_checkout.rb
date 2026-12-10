# frozen_string_literal: true

# Registering for a course, the way tickets are bought: a pending
# registration holds the seat for ten minutes while the student pays on our
# own page (My::CourseCheckoutsController), then CourseCheckoutSettlement
# confirms it. Students keep an account, so the hold belongs to a person.
class CourseCheckout
  class Error < StandardError; end

  HOLD = CourseRegistration::HOLD

  # One live hold per person and course: coming back reuses it at the price
  # it was held at, even if a price period ended meanwhile. A hold that ran
  # out starts again at the price of the day.
  #
  # entry: this person's place from the waitlist (CourseWaitlist.entry_for):
  # a seat held for them, or a head start before everyone else.
  def self.start!(offering:, user:, entry: nil)
    person = user&.person
    raise Error, "Finish setting up your profile first." unless person
    raise Error, "You're already registered for this course." if offering.course_registrations.confirmed.exists?(person: person)
    raise Error, "You've already requested a seat in this course." if offering.course_registrations.requested.exists?(person: person)

    offering.with_lock do
      # A hold of theirs that ran out and hasn't been swept yet would block a new one.
      offering.course_registrations.stale.where(person: person).update_all(status: "expired", updated_at: Time.current)
      held = offering.course_registrations.holding.find_by(person: person)
      return held if held

      raise Error, offering.registration_closed_reason || "Registration is currently closed" unless offering.accepting_from?(entry)

      price = offering.current_price
      registration = offering.course_registrations.create!(
        person: person, user: user, status: "pending", registered_at: Time.current, expires_at: HOLD.from_now,
        currency: offering.currency.presence || "usd", price_name: price.name,
        **CoursePricing.quote(offering, price.price_cents).attributes
      )
      CourseWaitlist.claim!(entry, registration) if entry
      registration
    end
  end
end
