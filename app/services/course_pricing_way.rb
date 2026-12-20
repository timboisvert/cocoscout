# frozen_string_literal: true

# Saving a course or a run as Pay what you can (Tim, 2026-12-19): the way,
# the minimum ($1.00 or more, or none), and the amounts students choose
# from when it has its own. Courses settings must allow it first.
class CoursePricingWay
  Choice = Data.define(:minimum_cents, :amounts, :another)

  # The form's fields read into a Choice, or the words of what's wrong.
  def self.read(organization, params, already: false)
    return "Your Courses settings don't allow Pay what you can. Switch it on in Courses settings, Fees." unless organization.course_pwyc_enabled? || already

    minimum = 0
    if params[:minimum_on] == "1"
      minimum = PricingOptions.cents_from(params[:minimum])
      return "Enter a minimum amount of at least $1.00, or turn off the minimum." if minimum.nil? || minimum < TicketTier::PWYC_LEAST_PAID_CENTS
    end
    own = params[:own_pwyc_amounts] == "1"
    amounts = own ? PricingOptions.amounts_from(params.dig(:pwyc, :pwyc_amounts)) : nil
    return "Enter at least one amount, or turn off the override." if own && amounts.blank?

    Choice.new(minimum_cents: minimum, amounts: amounts, another: (params.dig(:pwyc, :pwyc_another_amount) == "1" if own))
  end

  # Returns the record, or the words of what's wrong.
  def self.save!(record, params)
    choice = read(record.production.organization, params, already: record.pricing == "pay_what_you_can")
    return choice if choice.is_a?(String)

    apply!(record, choice)
  end

  def self.apply!(record, choice)
    attrs = { pricing: "pay_what_you_can", price_cents: choice.minimum_cents, pwyc_amounts: choice.amounts, pwyc_another_amount: choice.another }
    attrs[:own_prices] = true if record.is_a?(CourseOffering)
    record.update!(attrs)
    record
  end
end
