# frozen_string_literal: true

# Paying for a course over time (the 1.7 plan's §7, Courses): 2 payments,
# 4 payments, or a payment every month until the run starts. Equal
# payments that add up to exactly the price and its tax, the first at
# checkout (or when the seat is approved, for a course that approves each
# registration) and the rest a month apart, the last before the first
# session. Our fee and card processing are on each payment, paid the way
# the course's fees are set.
#
# The plan is a TicketPaymentPlan (kind course_over_time) whose subject is
# the registration; each TicketPlanPayment is one charge. The card is kept
# on the registration, the way CourseApproval keeps one: students have an
# account, not a patron record.
#
# The money. The registration's own columns are the whole sale (its fee
# columns the sum of every payment's). Each payment that's paid is its own
# line in the organization's balance, and in Books it waits in "Payments on
# seats held" until the last one, when the whole sale is recorded as course
# income. Sales tax on the whole sale is set aside from the first payment.
#
# A missed payment pauses nothing by itself: after three tries the
# course's team is notified, the student keeps their seat, and the team
# chooses (try the card again, stop the payments, or refund and remove).
class CoursePaymentPlans
  class Error < StandardError; end

  KIND = "course_over_time"
  # What Courses settings, a course, and a run can allow, in the order shown.
  WAYS = %w[2 4 monthly].freeze
  MOST_PAYMENTS = 12
  REMIND_DAYS = 3
  # A payment smaller than this isn't worth a charge of its own.
  MIN_PAYMENT_CENTS = 500
  NUMBER_WORDS = %w[zero one two three four five six seven eight nine ten eleven twelve].freeze

  Choice = Data.define(:key, :count, :label)
  Result = Struct.new(:ok, :error, keyword_init: true) do
    def ok? = ok
  end

  class << self
    # --- What's offered -----------------------------------------------------

    # What Courses settings allow.
    def allowed(organization)
      organization.course_pay_over_time? ? WAYS & organization.course_pay_over_time_choices.to_a : []
    end

    # What this run offers: its own choice when it has its own prices, else
    # its course's, else everything Courses settings allow.
    def ways(offering)
      allowed = allowed(offering.production.organization)
      return [] if allowed.empty?

      own = offering.pay_over_time_choices if offering.own_prices?
      own = CourseSetup.for(offering.production).pay_over_time_choices if own.nil?
      own.nil? ? allowed : allowed & own
    end

    # What this registration's checkout offers today: only the ways there's
    # still time for before the first session.
    def choices(registration, on: nil)
      offering = registration.course_offering
      base = registration.amount_cents.to_i + registration.tax_cents.to_i
      first_session = CoursePrices.first_session(offering)
      return [] if registration.pay_what_you_can? || !registration.ticket_fees? || base.zero? || first_session.nil?

      fit = payments_that_fit(on || CoursePrices.today(offering), first_session)
      offered = ways(offering)
      offered.filter_map do |key|
        count = key == "monthly" ? fit : key.to_i
        next if count < 2 || count > fit || base / count < MIN_PAYMENT_CENTS
        # Monthly that comes to 2 or 4 payments is the same as that choice.
        next if key == "monthly" && offered.include?(count.to_s)

        Choice.new(key: key, count: count, label: key == "monthly" ? "Monthly" : "#{count} payments")
      end
    end

    # How many payments a month apart, starting on a day, are all due before
    # the first session.
    def payments_that_fit(on, first_session)
      count = 0
      count += 1 while count < MOST_PAYMENTS && (on >> count) < first_session
      count
    end

    # --- The plan -----------------------------------------------------------

    def plan_for(registration)
      return nil unless registration

      TicketPaymentPlan.where(subject: registration, kind: KIND).order(:id).last
    end

    # The plan chosen at a checkout that isn't paid yet.
    def pending_for(registration)
      plan = plan_for(registration)
      plan if plan&.status == "pending"
    end

    # Whether this registration's money arrives a payment at a time.
    def on_plan?(registration)
      registration.persisted? && TicketPaymentPlan.where(subject: registration, kind: KIND).exists?
    end

    # What the card is charged now: the first payment of a plan chosen at
    # checkout, or nil when the registration is paid in full.
    def due_now_cents(registration)
      pending_for(registration)&.payments&.first&.total_cents
    end

    # Each payment of a registration paid in `count` payments from a day:
    # equal shares of the price and its tax, our fee and card processing on
    # each, a month apart and never after the day before the first session.
    def schedule(registration, count, on:)
      offering = registration.course_offering
      organization = offering.production.organization
      base = registration.amount_cents.to_i + registration.tax_cents.to_i
      last_day = (CoursePrices.first_session(offering) || (on >> count)) - 1
      TicketPricing.share(base, Array.new(count, 1)).sort.reverse.each_with_index.map do |share, index|
        priced = TicketPricing.quote(items: [ { price_cents: share, discount_cents: 0, tax_cents: 0 } ],
                                     fee_mode: registration.fee_mode.presence || "org", platform_fee_cents: CoursePricing.fee_cents(organization))
        { position: index + 1, due_on: [ [ on >> index, last_day ].min, on ].max, amount_cents: share,
          # Tax on the whole sale is set aside from the first payment.
          tax_cents: index.zero? ? registration.tax_cents.to_i : 0,
          platform_fee_cents: priced.platform_fee_cents, processing_cents: priced.processing_cents, buyer_fee_cents: priced.buyer_fee_cents,
          total_cents: priced.total_cents, org_net_cents: priced.org_net_cents }
      end
    end

    # The choice at checkout: "full", or one of the ways offered.
    def choose!(registration, key)
      raise Error, "Your hold on your seat ran out. Please start again." unless registration.pending? && !registration.hold_expired?

      TicketPaymentPlan.where(subject: registration, kind: KIND, status: "pending").destroy_all
      return nil if key.blank? || key == "full"

      choice = choices(registration).find { |offered| offered.key == key }
      raise Error, "That way to pay isn't offered for this course anymore. Choose another." unless choice

      person = registration.person
      rows = schedule(registration, choice.count, on: CoursePrices.today(registration.course_offering))
      TicketPaymentPlan.transaction do
        plan = TicketPaymentPlan.create!(organization: registration.organization, subject: registration, kind: KIND, status: "pending",
                                         payments_count: choice.count, amount_cents: rows.first[:total_cents],
                                         email: person&.email.presence || registration.user&.email_address, name: person&.name,
                                         next_due_on: rows.first[:due_on], last_due_on: rows.last[:due_on], consent: { "way" => key })
        rows.each { |row| plan.payments.create!(organization: plan.organization, **row) }
        plan
      end
    end

    def number_word(count) = NUMBER_WORDS[count] || count.to_s

    # The words beside the unchecked box, which are also the proof kept.
    def consent_words(plan)
      "I agree to these #{number_word(plan.payments.size)} payments on the card I enter today."
    end

    # The price moved after the way was chosen (a price period began): the
    # payments are worked out again, and the student looks them over.
    def stale?(plan)
      registration = plan.subject
      plan.payments.sum(&:amount_cents) != registration.amount_cents.to_i + registration.tax_cents.to_i
    end

    # At Pay: the box has to be checked. Keeps what was agreed to (the
    # words, each payment, when, and from where); returns an error's words,
    # or nil.
    def agree!(plan, agreed:, request: nil)
      return "Check the box to agree to the payments, or choose Pay in full." unless agreed

      if stale?(plan)
        choose!(plan.subject, plan.consent["way"])
        return "The price changed since you chose how to pay. Reload this page to see the payments as they are now."
      end

      plan.update!(consent: plan.consent.merge(
        "words" => consent_words(plan), "payments" => plan.payments.map { |payment| [ payment.due_on.iso8601, payment.total_cents ] },
        "at" => Time.current.iso8601, "ip" => request&.remote_ip, "browser" => request&.user_agent.to_s.first(300),
        "email" => plan.email, "name" => plan.name
      ))
      nil
    end

    # The first payment arrived (CourseCheckoutSettlement): the plan starts.
    # The rest are dated from today, the card the first was paid with is
    # kept, and the registration's fee columns become the sum of every
    # payment's.
    def activate!(registration, payment_intent_id)
      plan = pending_for(registration)
      return unless plan

      keep_card!(registration, payment_intent_id)
      redate!(plan, CoursePrices.today(registration.course_offering))
      payments = plan.payments.to_a
      first = payments.first
      plan.transaction do
        first.update!(status: "paid", paid_at: registration.paid_at || Time.current, stripe_payment_intent_id: payment_intent_id || registration.stripe_payment_intent_id,
                      stripe_charge_id: registration.stripe_charge_id, stripe_fee_cents: registration.stripe_fee_cents, tries: 1, last_tried_at: Time.current)
        plan.update!(status: "active", next_due_on: payments.second&.due_on, last_due_on: payments.last.due_on,
                     consent: plan.consent.merge("card" => card_words(registration)))
        restate!(registration, payments)
      end
      post_money!(first)
      plan
    end

    # Approved, and about to charge the saved card: the payments are dated
    # from today (CourseApproval).
    def redate!(plan, on)
      rows = schedule(plan.subject, plan.payments.size, on: on)
      plan.payments.each_with_index { |payment, index| payment.update!(due_on: rows[index][:due_on]) if payment.status == "due" }
    end

    # --- Each day -----------------------------------------------------------

    # Daily (MembershipSweepJob): a reminder 3 days before each payment,
    # then every payment that's due, or due another try.
    def run!(today = Date.current)
      remind!(today)
      due(today).find_each do |payment|
        charge!(payment) if payment.try_now?(today)
      rescue StandardError => e
        raise if Rails.env.test?

        Rails.logger.error("[CoursePaymentPlans] payment #{payment.id}: #{e.class}: #{e.message}")
      end
    end

    def remind!(today = Date.current)
      TicketPlanPayment.where(status: "due", reminders: 0, due_on: (today + 1)..(today + REMIND_DAYS)).joins(:ticket_payment_plan)
                       .where(ticket_payment_plans: { kind: KIND, status: "active" }).includes(:ticket_payment_plan).find_each do |payment|
        registration = payment.plan.subject
        next unless registration&.confirmed?

        payment.update!(reminders: 1)
        CourseRegistrationMailer.payment_reminder(registration, payment).deliver_later
      end
    end

    # One try at one payment, on the card kept with the registration, with
    # the student away.
    def charge!(payment)
      plan = payment.plan
      registration = plan.subject
      return payment unless plan.active? && payment.status.in?(%w[due failed])
      # A student who's no longer registered owes nothing more.
      return payment.tap { close!(plan) } unless registration&.confirmed?
      return failed!(payment, "No card is saved.") if registration.stripe_customer_id.blank? || registration.stripe_payment_method_id.blank?

      offering = registration.course_offering
      organization = plan.organization
      intent = Stripe::PaymentIntent.create(
        { amount: payment.total_cents, currency: registration.currency.presence || "usd",
          customer: registration.stripe_customer_id, payment_method: registration.stripe_payment_method_id,
          allowed_payment_method_types: [ "card" ], off_session: true, confirm: true,
          description: "#{offering.title}, payment #{payment.position} of #{plan.payments.size} · #{organization.name}".first(250),
          metadata: { type: "course_plan_payment", course_registration_id: registration.id, course_offering_id: offering.id,
                      ticket_plan_payment_id: payment.id, organization_id: organization.id },
          transfer_group: "org_#{organization.id}", **StatementDescriptor.params_for(organization) },
        { idempotency_key: "plan-payment-#{payment.id}-try-#{payment.tries + 1}" }
      )
      return failed!(payment, "The bank needs #{plan.name.presence || 'the cardholder'} to confirm the payment.") unless intent.status == "succeeded"

      paid!(payment, intent)
    rescue Stripe::CardError => e
      failed!(payment, e.message)
    end

    # --- What the course's team chooses ----------------------------------------

    # "Try the card again": one more try now, whatever the count.
    def retry!(payment)
      raise Error, "This payment isn't waiting to be paid." unless payment.plan.active? && payment.status.in?(%w[due failed])

      charge!(payment).status == "paid"
    rescue Stripe::StripeError => e
      raise Error, "We couldn't reach our payment provider, so nothing was charged. Try again in a moment. (#{e.message})"
    end

    # "Stop the payments": nothing more is charged, the student keeps their
    # seat, and what they paid is the sale.
    def stop!(plan, by: nil)
      raise Error, "These payments have already ended." unless plan.active?

      registration = plan.subject
      plan.transaction do
        plan.payments.select { |payment| payment.status.in?(%w[due failed]) }.each { |payment| payment.update!(status: "canceled") }
        plan.update!(status: "stopped", stopped_at: Time.current, stopped_by_id: by&.id, next_due_on: nil)
        restate!(registration, plan.payments.select { |payment| payment.status == "paid" }, settled: true)
      end
      recognize!(plan)
      forget_card!(registration)
      CourseRegistrationMailer.payments_stopped(registration, plan).deliver_later
      plan
    end

    # Everything the student paid goes back, payment by payment, and the
    # rest is never charged (CourseRegistrationRefundService). The whole
    # refund is reserved on the organization's balance first, so it's all
    # of it or none.
    def refund!(registration, keep_fees: false)
      plan = plan_for(registration)
      paid = plan.payments.select { |payment| payment.status == "paid" }
      organization = plan.organization
      back = paid.to_h { |payment| [ payment.id, keep_fees ? payment.amount_cents : payment.total_cents ] }
      reserved = []
      begin
        paid.each do |payment|
          debit = [ back[payment.id] - payment.platform_fee_cents, 0 ].max
          next unless debit.positive?

          OrgCashEntry.debit!(organization: organization, amount_cents: debit, source: payment, entry_type: "refund",
                              description: "Refund of course payment #{payment.position} of #{plan.payments.size}, registration ##{registration.id}",
                              held_for_it_cents: CocoScoutBalance.own_settling_cents(payment, "course_registration"))
          reserved << payment
        end
      rescue OrgCashEntry::InsufficientFunds
        reserved.each { |payment| OrgCashEntry.unpost!(source: payment, entry_type: "refund") }
        return Result.new(ok: false, error: "Your organization's held balance can't cover this refund right now.")
      end

      refunded = []
      error = nil
      paid.each do |payment|
        refund = Stripe::Refund.create(
          { payment_intent: payment.stripe_payment_intent_id, amount: back[payment.id],
            metadata: { organization_id: organization.id, course_registration_id: registration.id, ticket_plan_payment_id: payment.id } },
          { idempotency_key: "course-payment-refund-#{payment.id}-#{back[payment.id]}-#{Time.current.to_i / 600}" }
        )
        payment.update!(status: "refunded", refunded_cents: back[payment.id], stripe_refund_ids: payment.stripe_refund_ids + [ refund.id ])
        CocoScoutLedgerPoster.post_for!(payment)
        refunded << payment
      rescue Stripe::StripeError => e
        error = e.message
        break
      end
      # The money of a payment that wasn't refunded never left: its reservation is released.
      (paid - refunded).each { |payment| OrgCashEntry.unpost!(source: payment, entry_type: "refund") }
      return Result.new(ok: false, error: "Refund failed: #{error}") if refunded.empty? && paid.any?

      close!(plan)
      LedgerPosting.unpost!(source: plan, kind: "sale")
      registration.refund!(stripe_refund_id: refunded.first&.stripe_refund_ids&.last, refunded_cents: refunded.sum { |payment| back[payment.id] })
      forget_card!(registration)
      return Result.new(ok: true) if error.nil?

      left = paid.size - refunded.size
      Result.new(ok: false, error: "#{left == 1 ? 'One payment' : "#{left} payments"} couldn't be refunded (#{error}). The rest went back, and the student is off the run.")
    end

    # Removed without a refund (CourseRegistration#cancel!): nothing more
    # is charged, and what was paid is the sale.
    def removed!(registration)
      plan = plan_for(registration)
      return unless plan&.status.in?(%w[pending active])

      was_active = plan.active?
      close!(plan)
      return plan unless was_active

      recognize!(plan)
      forget_card!(registration)
      plan
    end

    # The plan is over with nothing more to charge (the student was
    # refunded or removed): what's still due is canceled.
    def close!(plan)
      return plan unless plan.status.in?(%w[pending active])

      plan.transaction do
        plan.payments.select { |payment| payment.status.in?(%w[due failed]) }.each { |payment| payment.update!(status: "canceled") }
        plan.update!(status: "stopped", stopped_at: Time.current, next_due_on: nil)
      end
      plan
    end

    # --- Changing the card ------------------------------------------------------

    # The card processor's own page, which comes back with the new card
    # saved to the registration's customer record.
    def change_card_session!(registration, success_url:, cancel_url:)
      raise Error, "There's no card to change." if registration.stripe_customer_id.blank?

      Stripe::Checkout::Session.create(mode: "setup", customer: registration.stripe_customer_id, currency: "usd",
                                       success_url: success_url, cancel_url: cancel_url,
                                       metadata: { type: "course_plan_card", course_registration_id: registration.id })
    end

    # The new card replaces the old one, and a payment that failed is tried
    # on it straight away.
    def finish_card_change!(registration, session_id)
      session = Stripe::Checkout::Session.retrieve({ id: session_id, expand: [ "setup_intent" ] })
      raise Error, "That card wasn't saved." unless session.customer == registration.stripe_customer_id && session.setup_intent&.status == "succeeded"

      old = registration.stripe_payment_method_id
      registration.update_columns(stripe_payment_method_id: session.setup_intent.payment_method)
      detach(old) if old.present? && old != registration.stripe_payment_method_id
      plan = plan_for(registration)
      missed = plan&.active? && plan.payments.find { |payment| payment.status == "failed" }
      charge!(missed) if missed
      registration
    end

    # "the Visa ending 4242", when the processor says; else "the card you saved".
    def card_words(registration)
      return "the card you saved" if registration.stripe_payment_method_id.blank?

      card = Stripe::PaymentMethod.retrieve(registration.stripe_payment_method_id).try(:card)
      card ? "the #{Ticketing::SavedCards::BRANDS[card.brand] || 'card'} ending #{card.last4}" : "the card you saved"
    rescue Stripe::StripeError
      "the card you saved"
    end

    # --- For pages -----------------------------------------------------------------

    # "2 of 4 payments made", "A payment was missed", for a roster row; nil
    # for a registration paid in full.
    def roster_words(plan)
      return nil unless plan && plan.status != "pending"

      payments = plan.payments.to_a
      made = payments.count { |payment| payment.status == "paid" }
      words = "#{made} of #{payments.size} payments made"
      case plan.status
      when "paid_off" then "Paid in #{payments.size} payments"
      when "stopped" then "#{words}, and the payments were stopped"
      else missed?(plan) ? "#{words}, and a payment was missed" : words
      end
    end

    # A payment failed all three tries, and the team hasn't chosen yet.
    def missed?(plan)
      plan.active? && plan.payments.any? { |payment| payment.status == "failed" && payment.tries >= TicketPlanPayment::MAX_TRIES }
    end

    # What's been paid, and what's still to come.
    def paid_cents(plan) = plan.payments.select { |payment| payment.status == "paid" }.sum(&:total_cents)
    def left_cents(plan) = plan.payments.select { |payment| payment.status.in?(%w[due failed]) }.sum(&:total_cents)

    # --- Books: what a payment's line in the balance means ------------------------

    # A payment (BooksPoster, entry type course_registration): the money
    # waits in "Payments on seats held"; tax on the whole sale is owed from
    # the first payment.
    def cash_lines(entry, payment)
      cents = entry.amount_cents
      production = payment.plan.subject&.course_offering&.production
      share = payment.amount_cents
      [ { account: :cocoscout_balance, amount_cents: cents },
        { account: :course_fees, amount_cents: share - cents, production: production },
        { account: :tax_to_remit, amount_cents: -payment.tax_cents, production: production },
        { account: :payments_on_seats_held, amount_cents: -(share - payment.tax_cents) } ]
    end

    # A payment refunded (entry type refund): the held money and its tax
    # taken back; the fees aren't.
    def refund_lines(entry, payment)
      cents = entry.amount_cents
      production = payment.plan.subject&.course_offering&.production
      share = payment.amount_cents
      [ { account: :cocoscout_balance, amount_cents: cents },
        { account: :payments_on_seats_held, amount_cents: share - payment.tax_cents },
        { account: :tax_to_remit, amount_cents: payment.tax_cents, production: production },
        { account: :course_fees, amount_cents: -(share + cents), production: production } ]
    end

    private

    def due(today)
      TicketPlanPayment.open.where("due_on <= ?", today).joins(:ticket_payment_plan)
                       .where(ticket_payment_plans: { kind: KIND, status: "active" }).includes(:ticket_payment_plan)
    end

    def paid!(payment, intent)
      plan = payment.plan
      registration = plan.subject
      charge = intent.latest_charge
      payment.update!(status: "paid", paid_at: Time.current, stripe_payment_intent_id: intent.id, stripe_charge_id: charge.respond_to?(:id) ? charge.id : charge,
                      tries: payment.tries + 1, last_tried_at: Time.current, failure: nil)
      record_fee!(payment)
      post_money!(payment)
      upcoming = plan.payments.reload.select { |other| other.status.in?(%w[due failed]) }.min_by(&:due_on)
      if upcoming
        plan.update!(next_due_on: upcoming.due_on)
      else
        plan.update!(status: "paid_off", next_due_on: nil)
        recognize!(plan)
        forget_card!(registration)
      end
      CourseRegistrationMailer.payment_receipt(registration, payment).deliver_later
      payment
    end

    # Three tries over 7 days, each with an email to the student. After the
    # third nothing is paused: the payment stays missed, and the course's
    # team is notified to choose.
    def failed!(payment, reason)
      plan = payment.plan
      registration = plan.subject
      payment.update!(status: "failed", tries: payment.tries + 1, last_tried_at: Time.current, failure: reason.to_s.first(250))
      last = payment.tries >= TicketPlanPayment::MAX_TRIES
      CourseRegistrationMailer.payment_failed(registration, payment, last: last).deliver_later
      notify_team(registration, payment) if payment.tries == TicketPlanPayment::MAX_TRIES
      payment
    end

    # One line in the organization's balance per payment, spendable on the
    # same terms as any course registration. BooksPoster and CocoScout's
    # own ledger follow from the row.
    def post_money!(payment)
      plan = payment.plan
      registration = plan.subject
      return unless payment.org_net_cents.positive?

      OrgCashEntry.post!(organization: plan.organization, entry_type: "course_registration", amount_cents: payment.org_net_cents, source: payment,
                         description: "Course payment #{payment.position} of #{plan.payments.size}, registration ##{registration.id} (#{registration.course_offering.title})",
                         occurred_at: payment.paid_at || Time.current)
    end

    # Paid off (or the payments stopped): what waited in "Payments on seats
    # held" is the sale.
    def recognize!(plan)
      registration = plan.subject
      paid = plan.payments.reload.select { |payment| payment.status == "paid" }
      held = paid.sum { |payment| payment.amount_cents - payment.tax_cents }
      return unless held.positive?

      day = CoursePrices.today(registration.course_offering)
      LedgerPosting.post!(organization: plan.organization, source: plan, kind: "sale", entry_date: day,
                          memo: "Course #{plan.status == 'paid_off' ? 'paid off' : 'payments stopped'}, registration ##{registration.id} (#{registration.course_offering.title})",
                          lines: [ { account: :payments_on_seats_held, amount_cents: held },
                                   { account: :course_income, amount_cents: -held, production: registration.course_offering.production } ])
    end

    # The registration's columns are the whole sale: its fee columns the
    # sum of these payments'. settled: the payments stopped, so the sale is
    # what was paid, and the price comes down to it.
    def restate!(registration, payments, settled: false)
      base = payments.sum(&:amount_cents)
      attrs = { platform_fee_cents: payments.sum(&:platform_fee_cents), processing_cents: payments.sum(&:processing_cents),
                buyer_fee_cents: payments.sum(&:buyer_fee_cents) }
      attrs[:amount_cents] = [ base - registration.tax_cents.to_i, 0 ].max if settled
      price_and_tax = (attrs[:amount_cents] || registration.amount_cents.to_i) + registration.tax_cents.to_i
      registration.update!(**attrs, cocoscout_fee_cents: price_and_tax - payments.sum(&:org_net_cents))
    end

    # The card processor's fee on the charge, for CocoScout's own ledger;
    # the registration keeps the sum. Best effort.
    def record_fee!(payment)
      return if payment.stripe_charge_id.blank?

      charge = Stripe::Charge.retrieve(payment.stripe_charge_id)
      return if charge.balance_transaction.blank?

      payment.update!(stripe_fee_cents: Stripe::BalanceTransaction.retrieve(charge.balance_transaction).fee)
      registration = payment.plan.subject
      registration.update_columns(stripe_fee_cents: payment.plan.payments.reload.sum { |other| other.stripe_fee_cents.to_i })
    rescue Stripe::StripeError => e
      Rails.logger.error("[CoursePaymentPlans] payment #{payment.id}: couldn't read the processing fee: #{e.message}")
    end

    # The card a first payment was made with, kept for the rest. A request
    # that was approved has its card already.
    def keep_card!(registration, payment_intent_id)
      return if payment_intent_id.blank?

      intent = Stripe::PaymentIntent.retrieve(payment_intent_id)
      used = intent.try(:payment_method)
      return if used.blank? || used == registration.stripe_payment_method_id

      registration.update_columns(stripe_payment_method_id: used, stripe_customer_id: registration.stripe_customer_id.presence || intent.try(:customer))
    rescue Stripe::StripeError => e
      Rails.logger.error("[CoursePaymentPlans] registration #{registration.id}: couldn't keep the card: #{e.message}")
    end

    # The card is removed when there's nothing left to charge.
    def forget_card!(registration)
      return if registration.stripe_payment_method_id.blank?

      detach(registration.stripe_payment_method_id)
      registration.update_columns(stripe_payment_method_id: nil)
    end

    def detach(payment_method_id)
      Stripe::PaymentMethod.detach(payment_method_id)
    rescue Stripe::StripeError => e
      Rails.logger.warn("[CoursePaymentPlans] couldn't remove #{payment_method_id}: #{e.message}")
    end

    # The course's team is notified that a payment was missed, as a notification.
    def notify_team(registration, payment)
      offering = registration.course_offering
      options = Rails.application.config.action_mailer.default_url_options || {}
      NotificationDeliveryService.deliver_to_team(
        template_key: "course_payment_missed_team", production: offering.production,
        variables: { person_name: registration.person&.name || "A student", course_title: offering.title,
                     amount: ActiveSupport::NumberHelper.number_to_currency(payment.total_cents / 100.0),
                     run_url: Rails.application.routes.url_helpers.manage_course_offering_url(offering, **options) }
      )
    rescue StandardError => e
      Rails.logger.error("[CoursePaymentPlans] team notice for payment #{payment.id}: #{e.class}: #{e.message}")
    end
  end
end
