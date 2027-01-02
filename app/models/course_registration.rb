# frozen_string_literal: true

class CourseRegistration < ApplicationRecord
  # The patron this belongs to (Patrons, the 1.7 plan's §3).
  include PatronSource

  # A course joined or left reaches that person's own calendar.
  include KeptOnPersonalCalendars

  def personal_calendar_whose = { person_ids: [ person_id, person_id_before_last_save ].compact.uniq }

  # A registration is priced like a ticket order of one (CoursePricing): 50
  # cents and card processing, paid on top by the student (buyer_fee_cents)
  # or absorbed by the organization. cocoscout_fee_cents is what the
  # organization gave up out of the price: both fees when it absorbs them,
  # nothing when the student pays on top. Registrations from before
  # 2026-12 have no fee_mode, and their cocoscout_fee_cents is the 10% they
  # were charged then.
  FEE_MODES = TicketingProfile::FEE_MODES
  validates :fee_mode, inclusion: { in: FEE_MODES }, allow_nil: true
  # A pending registration is the student's hold on a seat while they pay.
  HOLD = 10.minutes

  belongs_to :course_offering
  belongs_to :person
  belongs_to :user, optional: true
  # Started through the API (ApiKey), when it was.
  belongs_to :api_key, optional: true

  has_one :production, through: :course_offering

  # Keep the org's virtual cash ledger in step with this registration — the
  # credit posts on confirmation and restates itself whenever the amounts
  # change (e.g. the hourly Stripe-fee backfill), the refund debit on refund.
  after_save :sync_org_cash_entries
  # A registration changing state changes what the course took in and therefore
  # what anyone is owed from it — a refund, a cancellation, a confirmation all
  # bring the payout back in line here, whichever path they arrived by (the
  # manage page, the Stripe webhook, the console).
  after_save :resync_course_payout, if: :money_changed?
  after_commit -> { CocoScoutLedgerPoster.post_for!(self) },
               if: -> { (saved_changes.keys & %w[stripe_fee_cents amount_cents tax_cents buyer_fee_cents cocoscout_fee_cents platform_fee_cents]).any? }
  # The organization's servers hear about confirmations and refunds (Webhooks, the API).
  has_many :waitlist_entries, class_name: "CourseWaitlistEntry", dependent: :nullify
  after_commit :move_waitlist_along, on: :update
  after_commit :publish_api_status, if: -> { saved_change_to_status? && status.in?(%w[confirmed refunded]) }

  enum :status, {
    pending: "pending",
    confirmed: "confirmed",
    cancelled: "cancelled",
    refunded: "refunded",
    expired: "expired",
    # A course that approves each registration (CourseApproval): the card is
    # saved and the seat held until someone on the team approves or declines.
    requested: "requested",
    declined: "declined"
  }, default: :pending

  before_validation :assign_token, on: :create
  # What the student was told about every session, from the moment they're
  # in (CourseSessionChange reads it to know when a session moved).
  before_save :remember_sessions, if: -> { confirmed? && (status_changed? || told_sessions.blank?) && told_sessions.blank? }

  # Tax collected on it (CourseTax), reversed on a refund.
  has_many :tax_lines, as: :taxable, dependent: :delete_all
  belongs_to :added_by, class_name: "User", optional: true
  # Who approved or declined it (CourseApproval).
  belongs_to :decided_by, class_name: "User", optional: true

  CHANNELS = %w[online manual].freeze
  validates :channel, inclusion: { in: CHANNELS }
  validates :paid_via, inclusion: { in: CourseStudents::PAID_VIA }, allow_nil: true

  # "Cash", "Free", or nil for a card payment through CocoScout.
  def paid_words
    CourseStudents::PAID_WORDS[paid_via]
  end

  validates :amount_cents, presence: true, numericality: { greater_than_or_equal_to: 0 }
  validates :registered_at, presence: true

  scope :active, -> { where(status: %w[confirmed pending]) }
  scope :confirmed, -> { where(status: "confirmed") }
  scope :pending, -> { where(status: "pending") }
  # Live holds, and holds that ran out (ExpireTicketHoldsJob marks them expired).
  scope :holding, ->(at = Time.current) { where(status: "pending").where("course_registrations.expires_at > ?", at) }
  scope :stale, ->(at = Time.current) { where(status: "pending").where("course_registrations.expires_at <= ?", at) }

  # What a person's own pages show, the standing that matters most first. A
  # checkout never paid (pending, expired) and a request declined were never
  # a place in the course, so they aren't here.
  SHOWN_TO_STUDENT = %w[confirmed requested refunded cancelled].freeze
  scope :shown_to_student, -> { where(status: SHOWN_TO_STUDENT) }

  # One for each course, when someone registered more than once.
  def self.one_per_course(registrations)
    registrations.group_by(&:course_offering_id).values.map { |same| same.min_by { |r| [ SHOWN_TO_STUDENT.index(r.status), -r.registered_at.to_f ] } }
  end

  def hold_expired?
    pending? && expires_at.present? && expires_at <= Time.current
  end

  # What the student pays: the course, its tax, and the fees when they are
  # added on top.
  def total_cents
    amount_cents.to_i + tax_cents.to_i + buyer_fee_cents.to_i
  end

  # Pay what you can (Tim, 2026-12-19): pwyc_chosen is nil at a fixed price,
  # false while the student has yet to choose, true once they have.
  def pay_what_you_can? = !pwyc_chosen.nil?

  # What the student chose for the course: all in, the course and its tax;
  # shown before taxes and fees, the course alone.
  def pwyc_amount_cents
    return amount_cents.to_i + tax_cents.to_i unless course_offering.production.organization.course_prices_before_extras?

    # Before taxes and fees the tax goes on top, unless the organization's
    # own tax rule holds it inside the price: then it was inside the amount.
    CourseTax.quote(course_offering, amount_cents.to_i).mode == "included" ? amount_cents.to_i + tax_cents.to_i : amount_cents.to_i
  end

  # Cover the fees is asked when the amount holds them: all in, something
  # to pay, and the course passes the fees on.
  def pwyc_fees_asked?
    pay_what_you_can? && pwyc_chosen && pwyc_amount_cents.positive? &&
      !course_offering.production.organization.course_prices_before_extras? && course_offering.effective_fee_mode == "buyer"
  end

  # What the box on checkout asks next: the amount, the fees, or nothing.
  def pwyc_state
    return :ready unless pay_what_you_can?
    return :choose unless pwyc_chosen
    return :fees if pwyc_fees_asked? && pwyc_cover_fees.nil?

    :ready
  end

  # Priced like a ticket (50 cents and card processing), not the old 10%.
  def ticket_fees? = fee_mode.present?

  # What a refund gives the student: everything they paid, or with the fees
  # kept, the course and its tax.
  def refund_amount_cents(keep_fees: false)
    keep_fees ? amount_cents.to_i + tax_cents.to_i : total_cents
  end

  # What a refund takes from the organization's balance, as a ticket refund
  # does (TicketOrderRefund): what the student gets back, less our 50 cents,
  # which is never kept on a refund. The card processing is not returned to
  # us, so it stays the organization's. A registration from before courses
  # were priced like tickets gives back what the organization was credited.
  def refund_debit_cents(refund_cents = refunded_cents || total_cents)
    return org_net_cents unless ticket_fees?

    [ refund_cents - platform_fee_cents.to_i, 0 ].max
  end

  # Stripe's actual fee on the charge, from its balance transaction. Best
  # effort: an hourly backfill (BackfillStripeFeeJob) fills any gap.
  def record_stripe_fee!
    charge_id = stripe_charge_id
    if charge_id.blank? && stripe_payment_intent_id.present?
      charge_id = Stripe::PaymentIntent.retrieve(stripe_payment_intent_id).latest_charge
    end
    return if charge_id.blank?

    charge = Stripe::Charge.retrieve(charge_id)
    return if charge.balance_transaction.blank?

    update!(stripe_charge_id: charge_id, stripe_fee_cents: Stripe::BalanceTransaction.retrieve(charge.balance_transaction).fee)
  rescue Stripe::StripeError => e
    Rails.logger.error "Failed to fetch Stripe fee for registration #{id}: #{e.message}"
  end

  def formatted_amount
    return "$0" if amount_cents.nil? || amount_cents.zero?
    dollars = amount_cents / 100.0
    if dollars == dollars.to_i
      "$#{dollars.to_i}"
    else
      "$#{'%.2f' % dollars}"
    end
  end

  def organization
    course_offering&.production&.organization
  end

  # The org's net share of this registration — what CocoScout holds for them in
  # the shared Stripe balance. Mirrors OrgPayout.owed_cents_for_course, per row.
  # Tax collected is the org's to remit, so it rides along in full.
  def org_net_cents
    amount_cents.to_i - cocoscout_fee_cents.to_i + tax_cents.to_i
  end

  def cancel!
    update!(status: :cancelled, cancelled_at: Time.current)
    # Paid over time: nothing more is charged.
    CoursePaymentPlans.removed!(self)
    cleanup_questionnaire_invitation
  end

  # refunded_cents: what the student got back, when it is less than
  # everything they paid ("Keep the fees", or a part refund made at the
  # payment processor).
  def refund!(stripe_refund_id: nil, refunded_cents: nil)
    update!(
      status: :refunded,
      refunded_at: Time.current,
      refunded_cents: refunded_cents || self.refunded_cents || total_cents,
      stripe_refund_id: stripe_refund_id.presence || self.stripe_refund_id
    )
    CourseTax.reverse!(self)
    cleanup_questionnaire_invitation
  end

  # Post (or restate) this registration's lines in the org cash ledger. Only
  # money that actually entered the shared Stripe balance counts, so free seats
  # and hand-recorded registrations post nothing. A refund keeps both halves on
  # the ledger: the original credit and a matching refund debit.
  # Public so the one-time backfill can replay history through the same code.
  def sync_org_cash_entries
    return unless confirmed? || refunded?
    return if stripe_payment_intent_id.blank? && stripe_checkout_session_id.blank?
    # Paid over time: each payment posts its own line (CoursePaymentPlans).
    return if CoursePaymentPlans.on_plan?(self)

    org = organization
    return unless org

    net = org_net_cents
    return unless net.positive?

    OrgCashEntry.post!(
      organization: org,
      entry_type: "course_registration",
      amount_cents: net,
      source: self,
      description: "Course registration ##{id} (#{course_offering.title})",
      occurred_at: paid_at || registered_at
    )

    if refunded?
      OrgCashEntry.post!(
        organization: org,
        entry_type: "refund",
        amount_cents: -refund_debit_cents,
        source: self,
        description: "Refund of course registration ##{id}",
        occurred_at: refunded_at || Time.current
      )
    end
  end

  private

  def assign_token
    self.token ||= SecureRandom.urlsafe_base64(24)
  end

  def remember_sessions
    self.told_sessions = CourseSessionChange.snapshot(course_offering)
  end

  # A registration that is confirmed, or that leaves and frees its seat,
  # moves its run's waitlist along (CourseWaitlist), when the run has one.
  def move_waitlist_along
    return unless saved_change_to_status? && CourseWaitlistEntry.live.exists?(course_offering_id: course_offering_id)

    CourseWaitlistJob.perform_later(course_offering_id)
  end

  # A hold starting or lapsing moves no money; a confirmation, refund or
  # cancellation does.
  def money_changed?
    return true if saved_change_to_amount_cents? && !pending? && !expired?

    saved_change_to_status? && (%w[confirmed refunded cancelled] & saved_change_to_status.compact).any?
  end

  def resync_course_payout
    CoursePayoutCalculator.new(course_offering).resync!
  end

  def cleanup_questionnaire_invitation
    return unless course_offering.questionnaire_id?

    QuestionnaireInvitation.where(
      questionnaire_id: course_offering.questionnaire_id,
      invitee: person,
      context: course_offering
    ).destroy_all
  end

  def publish_api_status
    organization = course_offering&.production&.organization
    event = status == "confirmed" ? "registration.confirmed" : "registration.refunded"
    Webhooks.safely(event) do
      TimeZones.use(organization&.time_zone || TimeZones.default) do
        Webhooks.publish(organization, event) { { registration: Api::Presenters.registration(self) } }
      end
    end
  end
end
