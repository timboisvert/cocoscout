# frozen_string_literal: true

class CourseOffering < ApplicationRecord
  belongs_to :production
  belongs_to :contract, optional: true
  belongs_to :instructor_person, class_name: "Person", optional: true
  belongs_to :questionnaire, optional: true
  belongs_to :created_by_user, class_name: "User", optional: true
  has_many :course_registrations, dependent: :restrict_with_error
  # This run's own price periods, used while own_prices is on (CoursePrices).
  has_many :price_periods, class_name: "CoursePricePeriod", dependent: :destroy
  has_many :waitlist_entries, class_name: "CourseWaitlistEntry", dependent: :destroy
  has_many :course_offering_instructors, dependent: :destroy
  # A run paid when it is over has one payout. A run paid after each
  # session (CoursePayoutTiming) is paid in parts, one payout each, and
  # "its payout" is the latest part: the one being worked out or paid now.
  has_many :course_offering_payouts, dependent: :destroy
  has_one :course_offering_payout, -> { order(part_number: :desc, id: :desc) }
  has_many :org_payouts, dependent: :nullify
  # Session shows scoped to this run (see #sessions). Nullify (not destroy) on
  # delete so removing a run never deletes its Shows — importantly, a contract's
  # rental shows stay put — it just unlinks them from the deleted run.
  has_many :offering_shows, class_name: "Show", dependent: :nullify, inverse_of: :course_offering
  has_many :instructor_people, through: :course_offering_instructors, source: :person
  has_one :email_draft, as: :emailable, dependent: :destroy

  has_one :organization, through: :production

  has_rich_text :description
  has_rich_text :instructor_bio
  has_rich_text :instructor_preface

  has_one_attached :instructor_headshot
  has_one_attached :group_photo

  enum :status, {
    draft: "draft",
    open: "open",
    closed: "closed",
    completed: "completed",
    archived: "archived",
    # Not happening. Registrants are refunded, sessions cancelled, payouts
    # dissolved (CourseCancellationJob). Terminal, except for archiving.
    cancelled: "cancelled"
  }, default: :draft

  belongs_to :cancelled_by_user, class_name: "User", optional: true

  validates :short_code, presence: true, uniqueness: true
  validates :title, presence: true
  validates :price_cents, presence: true, numericality: { greater_than_or_equal_to: 0 }
  validates :capacity, numericality: { greater_than: 0 }, allow_nil: true
  validates :currency, presence: true

  before_validation :generate_short_code, on: :create
  after_create :ensure_instructor_role
  # A run under a contract that opens offers the contractor's mailing list
  # on its sign-up page: the list is made here if there isn't one
  # (ContractMailingLists; Newsletters, step 1, item 7).
  # The save that opens the run, or ties an open run to a contract, is
  # remembered until the commit: a later save in the same transaction would
  # hide what changed.
  after_save { @opened_under_contract ||= contract_id.present? && open? && (saved_change_to_status? || saved_change_to_contract_id?) }
  after_commit :offer_contractors_mailing_list, on: %i[create update], if: -> { @opened_under_contract }

  scope :active, -> { where(status: %w[open closed]) }
  scope :accepting, -> { open }
  scope :listed, -> { where(listed_in_directory: true) }

  # --- Pricing ---

  # Who pays our 50 cents and card processing on a registration: this run's
  # own choice, or the course's, or the organization's (Courses settings).
  validates :fee_mode, inclusion: { in: TicketingProfile::FEE_MODES }, allow_nil: true

  # Pay what you can (Tim, 2026-12-19): each student chooses what they pay,
  # at or above price_cents, the minimum. Copied from the course unless this
  # run has its own prices.
  validates :pricing, inclusion: { in: TicketTier::PRICINGS }

  def pay_what_you_can? = pricing == "pay_what_you_can"

  def effective_fee_mode
    fee_mode.presence || course_setup&.fee_mode.presence || production&.organization&.course_fee_mode.presence || "buyer"
  end

  # What a registration costs today: the regular price, or the price of the
  # period that covers today (CoursePrices, the one place that decides).
  def current_price = CoursePrices.current(self)

  def current_price_cents = current_price.price_cents

  # Whether each registration is approved before the student is charged.
  def approval_required? = CourseApproval.required?(self)

  # Whether students are shown how many seats are left: Courses settings'
  # choice, or the course's own (its Seats settings). A full run says so
  # either way.
  def seats_left_shown?
    (production.course_setup || CourseSetup.new(production: production)).seats_left_shown?
  end

  # The course's own settings (CourseSetup): this run uses its price and
  # seats unless it has its own.
  def course_setup = production&.course_setup

  # The course's only run that has not finished. There is no other run for
  # it to differ from, so its pages name no override: a setting it has
  # nothing of its own for is shown plainly, and saving it saves the
  # course's (Tim, 2026-12-10: "if a course has only one run ... you don't
  # show all the override stuff, right?"). A setting the run does have its
  # own value for still shows its switch, so it can be turned off.
  def only_run?
    CourseSetup::LIVE_STATUSES.include?(status.to_s) &&
      !CourseOffering.where(production_id: production_id, status: CourseSetup::LIVE_STATUSES).where.not(id: id).exists?
  end

  # A run with one date: that date has no instructors apart from the run's
  # to choose between (the same rule, one level down).
  def only_session?(show)
    show.show_instructors.empty? && lone_session?(show)
  end

  # No other date of this run is being held.
  def lone_session?(show)
    # Read once for a page that draws every session of the run.
    @held_session_ids ||= sessions.where(canceled: false).pluck(:id)
    (@held_session_ids - [ show.id ]).empty?
  end

  # Takes the course's regular price and seats wherever this run has none
  # of its own.
  def take_from_course
    setup = course_setup
    return if setup.nil?

    self.price_cents = setup.price_cents if !own_prices? && setup.price_cents
    self.pricing = setup.pricing unless own_prices?
    self.capacity = setup.capacity unless own_capacity?
  end

  # "Pay what you can, from $40.00" for a Pay what you can run.
  def formatted_price
    return pwyc_words if pay_what_you_can?

    format_cents(price_cents)
  end

  # What someone registering now pays.
  def formatted_current_price
    return pwyc_words if pay_what_you_can?

    format_cents(current_price_cents)
  end

  def pwyc_words
    price_cents.to_i.positive? ? "#{TicketTier::PWYC_NAME}, from #{format_cents(price_cents)}" : TicketTier::PWYC_NAME
  end


  # --- Capacity ---

  def confirmed_registrations_count
    if course_registrations.loaded?
      course_registrations.count { |r| r.status == "confirmed" }
    else
      course_registrations.where(status: :confirmed).count
    end
  end

  # Money in (registrations) − money out (platform fee + instructor payouts) =
  # profit. All values in cents. The single source of truth for course money,
  # used by the money hub and the financials screens.
  def financials_summary
    confirmed = course_registrations.confirmed
    refunded = course_registrations.refunded
    # Refunded registrations already leave the `confirmed` scope, so the money we
    # actually kept is just the confirmed sum — don't subtract refunds again.
    gross_cents = confirmed.sum(:amount_cents)
    owed_cents = OrgPayout.owed_cents_for_course(self)
    payout_cents = CourseOfferingPayoutLineItem.where(course_offering_payout_id: course_offering_payouts.select(:id)).sum(:amount_cents)

    {
      confirmed_count: confirmed.count,
      refunded_count: refunded.count,
      gross_cents: gross_cents,
      owed_cents: owed_cents,
      fee_cents: gross_cents - owed_cents,
      payout_cents: payout_cents,
      net_cents: payout_cents.positive? ? owed_cents - payout_cents : owed_cents
    }
  end

  # Confirmed registrations, live holds (students on the checkout page,
  # CourseCheckout), requests waiting for approval (CourseApproval), and seats held for people offered one from the
  # waitlist (CourseWaitlist), so a seat is never sold twice.
  def effective_registrations_count
    confirmed_registrations_count + course_registrations.holding.count + course_registrations.requested.count +
      waitlist_entries.holding_a_spot.count
  end

  def spots_remaining
    return nil unless capacity.present?
    [ capacity - effective_registrations_count, 0 ].max
  end

  def full?
    capacity.present? && effective_registrations_count >= capacity
  end

  # --- Registration status ---

  def accepting_registrations?
    open? &&
      !full? &&
      !head_start? &&
      (opens_at.nil? || Time.current >= opens_at) &&
      (closes_at.nil? || Time.current <= closes_at)
  end

  # Open only to the people on its course's next run list, until
  # head_start_until (CourseWaitlist.open_to_list!).
  def head_start? = head_start_until.present? && Time.current < head_start_until

  # Whether this person, let in by their waitlist entry (an offered seat or
  # a head start), can register now.
  def accepting_from?(entry)
    return accepting_registrations? if entry.nil?
    return false unless open? && (closes_at.nil? || Time.current <= closes_at)

    entry.offer_live? || (entry.invited? && !full? && (opens_at.nil? || Time.current >= opens_at))
  end

  def registration_closed_reason
    return nil if accepting_registrations?
    return "This course has been cancelled" if cancelled?
    return "Registration is not yet open" unless open?
    return "This course is full" if full?
    return "Registration opens to everyone on #{head_start_until.in_time_zone(CoursePrices.zone(production.organization)).strftime('%A, %B %-d')}" if head_start?
    return "Registration has not started yet" if opens_at.present? && Time.current < opens_at
    return "Registration has closed" if closes_at.present? && Time.current > closes_at
    "Registration is currently closed"
  end

  # --- Short URL ---

  def short_url_path
    "/c/#{short_code}"
  end

  # --- Course sessions (shows) ---

  # Sessions belonging to THIS run only. A course production can hold multiple
  # runs (offerings); each session (Show, event_type "class") is scoped by
  # course_offering_id so one run never shows another run's sessions.
  def sessions
    production.shows.where(course_offering_id: id).order(:date_and_time)
  end

  def upcoming_sessions
    sessions.where("date_and_time >= ?", Time.current)
  end

  # --- Instructors ---

  private

  def offer_contractors_mailing_list
    @opened_under_contract = false
    ContractMailingLists.ensure!(contract) if contract
  rescue StandardError => e
    Rails.logger.error("[CourseOffering] #{id} offer mailing list: #{e.class}: #{e.message}")
  end

  def generate_short_code
    return if short_code.present?
    self.short_code = ShortKeyService.generate(type: :course)
  end

  def ensure_instructor_role
    production.roles.find_or_create_by!(name: "Instructor") do |role|
      role.quantity = 1
    end
  end

  def format_cents(cents)
    return "$0" if cents.nil? || cents.zero?
    dollars = cents / 100.0
    if dollars == dollars.to_i
      "$#{dollars.to_i}"
    else
      "$#{'%.2f' % dollars}"
    end
  end
end
