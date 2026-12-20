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
  #
  # amount_cents: on a Pay what you can course, what the student chose for
  # it on the course page; without one they choose it at checkout.
  def self.start!(offering:, user:, entry: nil, amount_cents: nil)
    person = user&.person
    raise Error, "Finish setting up your profile first." unless person
    raise Error, "You're already registered for this course." if offering.course_registrations.confirmed.exists?(person: person)
    raise Error, "You've already requested a seat in this course." if offering.course_registrations.requested.exists?(person: person)

    offering.with_lock do
      # A hold of theirs that ran out and hasn't been swept yet would block a new one.
      offering.course_registrations.stale.where(person: person).update_all(status: "expired", updated_at: Time.current)
      pwyc = offering.pay_what_you_can?
      if pwyc && amount_cents && (error = PricingOptions.for_course(offering).amount_error(amount_cents))
        raise Error, error
      end
      held = offering.course_registrations.holding.find_by(person: person)
      if held
        choose_amount!(held, amount_cents) if pwyc && amount_cents && held.pay_what_you_can? && held.pwyc_amount_cents != amount_cents
        return held
      end

      raise Error, offering.registration_closed_reason || "Registration is currently closed" unless offering.accepting_from?(entry)

      price = offering.current_price
      priced = pwyc ? CoursePricing.pwyc_quote(offering, amount_cents || price.price_cents) : CoursePricing.quote(offering, price.price_cents)
      registration = offering.course_registrations.create!(
        person: person, user: user, status: "pending", registered_at: Time.current, expires_at: HOLD.from_now,
        currency: offering.currency.presence || "usd", price_name: price.name,
        pwyc_chosen: (amount_cents.present? if pwyc),
        **priced.attributes
      )
      CourseWaitlist.claim!(entry, registration) if entry
      registration
    end
  end

  # The amount chosen on checkout (Pay what you can): the registration is
  # priced again, and Cover the fees is asked again.
  def self.choose_amount!(registration, amount_cents)
    offering = registration.course_offering
    raise Error, "This course isn't Pay what you can." unless registration.pay_what_you_can? && offering.pay_what_you_can?
    raise Error, "Your hold on your seat ran out. Please start again." unless registration.pending? && !registration.hold_expired?
    if (error = PricingOptions.for_course(offering).amount_error(amount_cents))
      raise Error, error
    end

    registration.update!(pwyc_chosen: true, pwyc_cover_fees: nil, **CoursePricing.pwyc_quote(offering, amount_cents).attributes)
  end

  # Why a held Pay what you can registration can't be paid as it stands
  # (the minimum is checked again when they pay, plan section 5), or nil.
  def self.amount_problem(registration)
    return unless registration.pay_what_you_can? && registration.pwyc_chosen

    offering = registration.course_offering
    return "#{offering.title} is no longer Pay what you can. Please start again." unless offering.pay_what_you_can?

    PricingOptions.for_course(offering).amount_error(registration.pwyc_amount_cents)
  end

  # Cover the fees, or not: one of two buttons.
  def self.choose_fees!(registration, covered)
    raise Error, "Choose what you would like to pay first." unless registration.pwyc_chosen
    raise Error, "Your hold on your seat ran out. Please start again." unless registration.pending? && !registration.hold_expired?

    offering = registration.course_offering
    registration.update!(pwyc_cover_fees: covered, **CoursePricing.pwyc_quote(offering, registration.pwyc_amount_cents, covered: covered).attributes)
  end
end
