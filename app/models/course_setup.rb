# frozen_string_literal: true

# A course's own settings (a course is a production of type "course"; its
# runs are CourseOfferings): its regular price, its seats, and who pays the
# fees when that differs from Courses settings. Its price periods are
# CoursePricePeriods on the production.
#
# Three levels, like ticketing: Courses settings, then the course, then a
# run. A run uses the course's price and seats unless it has its own
# (own_prices, own_capacity), and they are copied onto the run, so everything
# that reads a run's price_cents or capacity keeps working.
class CourseSetup < ApplicationRecord
  belongs_to :production

  validates :price_cents, numericality: { greater_than_or_equal_to: 0 }, allow_nil: true
  validates :capacity, numericality: { greater_than: 0 }, allow_nil: true
  validates :fee_mode, inclusion: { in: TicketingProfile::FEE_MODES }, allow_nil: true
  validates :pricing, inclusion: { in: TicketTier::PRICINGS }
  validate :pay_what_you_can_minimum

  def pay_what_you_can? = pricing == "pay_what_you_can"

  before_save :own_what_differs
  after_save :copy_to_runs, unless: :skip_copy

  # Set while a course's settings are first written from its runs (ensure!),
  # when there is nothing to copy back down.
  attr_accessor :skip_copy

  # Runs whose price and seats can still change: not over, not canceled.
  LIVE_STATUSES = %w[draft open closed].freeze

  def self.for(production)
    find_by(production: production) || new(production: production)
  end

  # A course that has runs but no settings of its own yet (one made before
  # courses had them) takes its latest run's price and seats, and a run that
  # differs keeps its own: the same rule the migration applied.
  def self.ensure!(production)
    existing = find_by(production: production)
    return existing if existing

    runs = production.course_offerings.order(created_at: :desc, id: :desc).to_a
    latest = runs.first
    setup = new(production: production, price_cents: latest&.price_cents, capacity: latest&.capacity, skip_copy: true)
    transaction do
      setup.save!
      runs.drop(1).each do |run|
        own_prices = run.price_cents != latest.price_cents
        own_capacity = run.capacity != latest.capacity
        run.update_columns(own_prices: own_prices, own_capacity: own_capacity) if own_prices || own_capacity
      end
    end
    setup.skip_copy = false
    setup
  end

  def runs
    production.course_offerings.where(status: LIVE_STATUSES)
  end

  # Seats and approval come from Courses settings unless the course has its
  # own (own_seats, own_approval), as its fees and waitlist do. While a
  # course uses Courses settings' seats its capacity is kept the same as
  # theirs (and copied to its runs), so everything that reads the course's
  # or a run's capacity keeps working.
  def seats_left_shown?
    own_seats? ? show_seats_left? : production.organization.course_show_seats_left?
  end

  def approval?
    own_approval? ? approval_required? : production.organization.course_approval_required?
  end

  # Courses settings' seats changed: every course without its own takes them.
  def self.take_courses_settings_seats!(organization)
    joins(:production).where(productions: { organization_id: organization.id }, own_seats: false).find_each do |setup|
      setup.update!(capacity: organization.course_capacity)
    end
  end

  # A run just set up with a price, seats, and perhaps an early price that
  # ends early_days_before the first session (the set-up steps). The first
  # run of a course gives the course its prices and seats: the early price
  # becomes a period named "Early bird", which lands right for every later
  # run. A later run uses the course's when what was entered matches them,
  # and keeps its own when it differs.
  #
  # inherit_when_blank: with no early price entered, the run uses whatever
  # periods the course has. False when the course's one period was offered
  # in the form and the person took it out.
  def self.adopt_run!(offering, early_price_cents: nil, early_days_before: nil, inherit_when_blank: true)
    production = offering.production
    early = early_price_cents && early_days_before ? [ early_price_cents, [ early_days_before.to_i, 0 ].max ] : nil
    setup = production.course_setup

    if setup.nil?
      create!(production: production, price_cents: offering.price_cents, capacity: offering.capacity)
      CoursePricePeriod.create!(production: production, name: "Early bird", price_cents: early[0], ends_days_before: early[1]) if early
      return
    end

    course_rows = CoursePricePeriod.of_course(production.id).map { |period| [ period.price_cents, period.ends_days_before ] }
    same_periods = early ? course_rows == [ early ] : (inherit_when_blank || course_rows.empty?)
    own_prices = offering.price_cents != setup.price_cents || offering.pricing != setup.pricing || !same_periods
    offering.update!(own_prices: own_prices, own_capacity: offering.capacity != setup.capacity)
    offering.price_periods.create!(name: "Early bird", price_cents: early[0], ends_days_before: early[1]) if own_prices && early
  end

  private

  # Seats or approval written straight onto the course (the set-up steps, a
  # course's only run) are its own once they differ from Courses settings'.
  def own_what_differs
    organization = production.organization
    self.own_seats = true if capacity_changed? && !own_seats_changed? && capacity != organization.course_capacity
    self.own_approval = true if approval_required_changed? && !own_approval_changed? && approval_required != organization.course_approval_required
  end

  def copy_to_runs
    runs.where(own_prices: false).update_all(price_cents: price_cents) if saved_change_to_price_cents? && price_cents
    runs.where(own_capacity: false).update_all(capacity: capacity) if saved_change_to_capacity?
    runs.where(own_prices: false).update_all(pricing: pricing) if saved_change_to_pricing?
  end

  # A minimum is $1.00 or more; $0.00 is no minimum.
  def pay_what_you_can_minimum
    return unless pay_what_you_can? && price_cents.to_i.positive? && price_cents < TicketTier::PWYC_LEAST_PAID_CENTS

    errors.add(:base, "Enter a minimum amount of at least $1.00, or turn off the minimum.")
  end
end
