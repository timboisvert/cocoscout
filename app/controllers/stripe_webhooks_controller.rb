# frozen_string_literal: true

class StripeWebhooksController < ApplicationController
  # Webhooks don't use CSRF or session auth
  skip_before_action :verify_authenticity_token
  allow_unauthenticated_access

  # POST /webhooks/stripe
  def create
    payload = request.body.read
    sig_header = request.env["HTTP_STRIPE_SIGNATURE"]

    event = verified_event(payload, sig_header)
    return head :bad_request unless event

    # Stripe redelivers on any non-2xx, and money-moving handlers must not run
    # twice for the same event. First writer wins; everyone else no-ops. A
    # handler that fails answers 500 and frees the claim, so the money isn't
    # lost: Stripe's next delivery runs it again.
    return head :ok unless WebhookEvent.claim!(provider: "stripe", event_id: event.id, event_type: event.type)

    begin
      handle_event(event)
    rescue StandardError => e
      WebhookEvent.fail!(provider: "stripe", event_id: event.id, error: e)
      Rails.error.report(e, handled: true, context: { stripe_event: event.id, type: event.type })
      Rails.logger.error("[StripeWebhooks] #{event.type} #{event.id} failed: #{e.class}: #{e.message}")
      return head :internal_server_error
    end

    WebhookEvent.finish!(provider: "stripe", event_id: event.id)
    head :ok
  end

  private

  def handle_event(event)
    case event.type
    when "checkout.session.completed", "checkout.session.async_payment_succeeded"
      handle_checkout_completed(event.data.object)
    when "checkout.session.async_payment_failed"
      handle_checkout_async_failed(event.data.object)
    when "charge.refunded"
      handle_charge_refunded(event.data.object)
    when "customer.subscription.created", "customer.subscription.updated", "customer.subscription.deleted"
      handle_subscription_event(event.data.object)
    when "invoice.paid", "invoice.payment_failed"
      record_invoice(event.data.object, event.type)
      handle_invoice_event(event.data.object)
    when "invoice.created", "invoice.finalized", "invoice.updated", "invoice.voided", "invoice.marked_uncollectible"
      record_invoice(event.data.object, event.type)
    when "account.updated"
      handle_connect_account_updated(event.data.object)
    when "transfer.reversed"
      handle_transfer_reversed(event.data.object)
    when "payout.failed"
      handle_connect_payout_failed(event.data.object, event.account)
    when "payout.created"
      ConnectPayoutTracker.created!(event.data.object, event.account) if event.account
    when "payout.paid"
      ConnectPayoutTracker.paid!(event.data.object, event.account) if event.account
    when "charge.dispute.created", "charge.dispute.updated", "charge.dispute.closed"
      # Updated carries a response sent, or an inquiry that became a dispute:
      # the status is kept, and money moves only when the status says so.
      TicketDispute.handle(event.data.object)
    when "payment_intent.succeeded", "payment_intent.payment_failed"
      intent = event.data.object
      if intent.metadata&.[]("type") == "ticket_purchase"
        handle_ticket_purchase_payment(intent, event.type)
      elsif intent.metadata&.[]("type") == "ticket_order"
        handle_ticket_order_payment(intent, event.type)
      elsif intent.metadata&.[]("type") == "course_registration"
        handle_course_registration_payment(intent, event.type)
      elsif intent.metadata&.[]("type") == "balance_top_up"
        handle_balance_top_up(intent, event.type)
      elsif intent.metadata&.[]("type") == EmailPackPurchase::KIND
        # Emails for Newsletters paid by card: the pack is added if the page
        # that took the card never came back (idempotent).
        EmailPackPurchase.settle!(intent) if event.type == "payment_intent.succeeded"
      else
        handle_payout_funding(intent, event.type)
      end
    end
  end

  # Connect platforms need TWO Stripe endpoints on this URL: one for events on
  # our own account (funding PaymentIntents, subscriptions, transfer reversals)
  # and one for events on connected accounts (a payee finishing onboarding, or
  # their bank rejecting a deposit). Stripe mints a separate signing secret per
  # endpoint, so we have to accept either.
  #
  # Try each configured secret; the first that verifies wins. A payload that
  # matches none is not from Stripe.
  def verified_event(payload, sig_header)
    webhook_secrets.each do |secret|
      return Stripe::Webhook.construct_event(payload, sig_header, secret)
    rescue Stripe::SignatureVerificationError
      next
    rescue JSON::ParserError
      return nil
    end
    nil
  end

  def webhook_secrets
    [
      ENV["STRIPE_WEBHOOK_SECRET"],
      ENV["STRIPE_CONNECT_WEBHOOK_SECRET"],
      Rails.application.credentials.dig(:stripe, :webhook_secret)
    ].compact_blank.uniq
  end

  # A payout batch's funding PaymentIntent settled (ACH) or failed. On success,
  # the run is marked funded and its transfers go out, in a job
  # (PayoutRunDebitClearedJob): one payee after another takes longer than a
  # webhook may. On failure, mark it failed. Guarded by
  # funding_payment_intent_id so non-batch PIs are ignored.
  def handle_payout_funding(intent, event_type)
    batch = PayoutBatch.find_by(funding_payment_intent_id: intent.id)
    return unless batch

    if event_type == "payment_intent.succeeded"
      PayoutRunDebitClearedJob.perform_later(batch.id, intent.amount)
    else
      PayoutBatchService.funding_failed!(batch, reason: intent.try(:last_payment_error)&.try(:message))
      # A bounced debit used to be silent — the run just sat there "failed"
      # while everyone assumed the money was moving.
      PayoutFundingFailedNotificationJob.perform_later(batch.id)
    end
  end

  # A ticket buyer's payment. Success settles the order (idempotently — the
  # buyer's return page may already have); a failure leaves the hold to run
  # out so they can try another card.
  def handle_ticket_order_payment(intent, event_type)
    return unless event_type == "payment_intent.succeeded"

    order = TicketOrder.find_by(id: intent.metadata["ticket_order_id"])
    return unless order && order.stripe_payment_intent_id.in?([ nil, intent.id ])

    TicketOrderSettlement.settle!(order, payment_intent_id: intent.id, charge_id: intent.latest_charge, amount_cents: intent.amount)
  end

  # A checkout's payment (one or several shows). Success settles every order
  # in it, idempotently, like a single order.
  def handle_ticket_purchase_payment(intent, event_type)
    return unless event_type == "payment_intent.succeeded"

    purchase = TicketPurchase.find_by(id: intent.metadata["ticket_purchase_id"])
    return unless purchase && purchase.stripe_payment_intent_id.in?([ nil, intent.id ])

    TicketPurchaseSettlement.settle!(purchase, payment_intent_id: intent.id, charge_id: intent.latest_charge, amount_cents: intent.amount)
  end

  # Money a theater added to its CocoScout balance from its bank landed (or
  # bounced). Landing also issues any refund that was waiting on it.
  def handle_balance_top_up(intent, event_type)
    top_up = BalanceTopUp.find_by(id: intent.metadata["balance_top_up_id"], stripe_payment_intent_id: intent.id)
    return unless top_up

    if event_type == "payment_intent.succeeded"
      BalanceTopUpService.settle!(top_up)
    else
      BalanceTopUpService.fail!(top_up, intent.last_payment_error&.message || "The payment didn't go through.")
    end
  end

  # A Connect transfer was reversed — the money never reached the payee. Route
  # it through the same path as a bank return so the ledger, the sources and
  # the run's status all follow.
  def handle_transfer_reversed(transfer)
    if (withdrawal = BalanceWithdrawal.find_by(stripe_transfer_id: transfer.id))
      BalanceWithdrawalService.reversed!(withdrawal)
      return
    end

    item = PayoutBatchItem.find_by(stripe_transfer_id: transfer.id)
    return unless item&.paid?

    # A reversal puts the money back in OUR platform balance (unlike a bank
    # return, where it lands in the payee's Connect balance) — so the org's
    # cash ledger gets it back too.
    PayoutBatchService.return_item!(item, reason: "Transfer reversed", cash_returned: true)
  end

  # A payout from a payee's Stripe balance to their own bank failed — a closed
  # account, or details that don't match. This is the only signal we get for a
  # bank rejection; our transfer succeeded days earlier.
  #
  # Stripe reports the payee's account and an amount, not our item id, and one
  # Stripe payout can bundle several of our transfers. We act only when a single
  # unreturned paid item matches that amount exactly. Anything ambiguous is
  # reported rather than guessed at — a wrong guess corrupts the ledger.
  def handle_connect_payout_failed(payout, account_id)
    return unless account_id

    payee = StripeConnectService.payee_for_account(account_id)
    return unless payee

    # Which of our transfers the payout carried, read from Stripe; only when
    # that can't be read, the old guess by amount (and never for a theater's
    # own account, where a withdrawal could share the amount).
    exact = ConnectPayoutTracker.failed!(payout, account_id, reason: failure_reason(payout))
    unless exact.nil?
      exact.each { |item| PayoutBatchService.return_item!(item, reason: failure_reason(payout)) }
      return
    end
    return if payee.is_a?(Organization)

    candidates = PayoutBatchItem.where(payee: payee, status: "paid").order(paid_at: :desc).to_a
    matches = candidates.select { |i| i.amount_cents == payout.amount }

    if matches.one?
      PayoutBatchService.return_item!(matches.first, reason: failure_reason(payout))
    else
      Rails.logger.warn(
        "[stripe] payout.failed for account #{account_id} (#{payout.amount}c) matched " \
        "#{matches.size} paid items — not guessing; flagging the payee instead."
      )
      PayoutAccountProblemNotificationJob.perform_later(payee.class.name, payee.id, payout.amount, failure_reason(payout))
    end
  end

  def failure_reason(payout)
    [ payout.try(:failure_message), payout.try(:failure_code) ].compact.reject(&:blank?).first ||
      "The bank rejected the deposit"
  end

  # A payee's Connect Express account changed (finished onboarding, payouts
  # enabled/disabled, new requirements). Refresh our columns from the event.
  def handle_connect_account_updated(account)
    payee = StripeConnectService.payee_for_account(account.id)
    return unless payee

    StripeConnectService.new(payee).sync_account(account)

    # A worker's payout ability changed — re-evaluate their staff memberships.
    # Onboarding completes only when they've also acknowledged (see
    # refresh_onboarding_state!); a connected bank alone isn't enough.
    if payee.is_a?(Person)
      OrganizationStaffMember.where(person_id: payee.id).find_each(&:refresh_onboarding_state!)
    end

    # They can be paid now — so pay them. Money debited from the org has been
    # parked on a funded run waiting for exactly this. The daily sweep would
    # catch it tomorrow morning; this makes the usual case immediate.
    RetryParkedPayoutsJob.perform_later(payee: payee) if payee.respond_to?(:can_receive_payouts?) && payee.can_receive_payouts?

    # An ORG connecting its bank may have contract money collected before it
    # could be remitted — queue it now that there's somewhere to send it.
    ContractPaymentCollection.remit_pending!(payee) if payee.is_a?(Organization) && payee.can_receive_payouts?
  rescue StripeConnectService::Error => e
    Rails.logger.warn("Connect account.updated sync failed for #{account.id}: #{e.message}")
  end

  # Sync an org's subscription state from a Stripe subscription object.
  # SubscriptionSyncService maps non-access statuses (canceled, etc.) back to the
  # free tier, so the deleted event is handled by the same path.
  def handle_subscription_event(subscription)
    organization = organization_for_subscription(subscription)
    return unless organization

    SubscriptionSyncService.new(organization, subscription).call
    FirstSetup.pro_started!(organization) if organization.reload.on_paid_plan?
  end

  # Every bill Stripe sends an org is mirrored to BillingInvoice. The event
  # carries no payments, so a paid one is fetched with them (that's how its
  # charge is matched later).
  def record_invoice(invoice, event_type)
    record = begin
      if event_type == "invoice.paid"
        invoice = Stripe::Invoice.retrieve({ id: invoice.id, expand: [ "payments" ] })
      end
      event_type == "invoice.payment_failed" ? BillingInvoiceSync.payment_failed!(invoice) : BillingInvoiceSync.sync!(invoice)
    rescue Stripe::StripeError => e
      Rails.logger.warn("[StripeWebhooks] couldn't fetch invoice #{invoice.id}: #{e.message}")
      BillingInvoiceSync.sync!(invoice)
    end
    # A usage bill Stripe just drafted is corrected to the people CocoScout
    # paid, before Stripe finalizes and charges it. A Stripe error here
    # answers 500, and Stripe keeps the draft until it goes through.
    # (A bill issued again by UsageRebill gets its lines there.)
    UsageInvoiceCorrection.apply!(record) if event_type == "invoice.created" && BillingInvoiceSync.rebill_month(invoice).nil?
    # The owner hears about each bill when it's issued, and gets a receipt
    # when it's paid.
    return unless record

    BillingInvoiceEmailJob.perform_later(record.id, "bill") if event_type == "invoice.finalized"
    BillingInvoiceRefreshJob.set(wait: 2.hours).perform_later(record.id) if event_type == "invoice.finalized" && record.status == "open"
    BillingInvoiceEmailJob.perform_later(record.id, "receipt") if event_type == "invoice.paid"
    # A payment that didn't go through is emailed too (Stripe's own emails
    # are off). Not a new subscription's first payment: the person is at the
    # checkout, watching it fail.
    if event_type == "invoice.payment_failed" && invoice.to_hash[:billing_reason] != "subscription_create"
      BillingInvoiceEmailJob.perform_later(record.id, "failed")
    end
  end

  def handle_invoice_event(invoice)
    subscription_id = invoice_subscription_id(invoice)
    return if subscription_id.blank?

    organization = Organization.find_by(stripe_subscription_id: subscription_id) ||
                   Organization.find_by(staffing_subscription_id: subscription_id) ||
                   Organization.find_by(stripe_customer_id: invoice.to_hash[:customer])
    return unless organization
    return if subscription_id == organization.staffing_subscription_id

    SubscriptionSyncService.from_id(organization, subscription_id)
  rescue Stripe::StripeError => e
    Rails.logger.error "Failed to sync subscription from invoice: #{e.message}"
  end

  # Newer Stripe API versions moved an invoice's subscription under
  # parent.subscription_details; older ones kept it at the top level.
  def invoice_subscription_id(invoice)
    hash = invoice.to_hash.deep_stringify_keys
    subscription = hash.dig("parent", "subscription_details", "subscription") || hash["subscription"]
    subscription.is_a?(Hash) ? subscription["id"] : subscription.presence
  end

  def organization_for_subscription(subscription)
    metadata_org_id = subscription.respond_to?(:metadata) ? subscription.metadata["organization_id"] : nil

    Organization.find_by(id: metadata_org_id) ||
      Organization.find_by(stripe_subscription_id: subscription.id) ||
      Organization.find_by(stripe_customer_id: subscription.customer)
  end

  def handle_checkout_completed(session)
    metadata = session.metadata

    # A bank debit finishes checkout days before its money arrives
    # (payment_status "unpaid"). Nothing is marked paid, credited or remitted
    # until Stripe says it's paid: on checkout.session.async_payment_succeeded
    # for those, at completion for cards and wallets.
    unless session.payment_status.to_s.in?(%w[paid no_payment_required])
      Rails.logger.info("[StripeWebhooks] checkout #{session.id} completed unpaid (#{session.payment_status}); waiting for the money")
      return
    end

    # Pro monthly: the card or bank is saved; Pro starts on the monthly bill.
    if metadata["kind"] == ProMonthlyStart::KIND
      organization = Organization.find_by(id: metadata["organization_id"])
      ProMonthlyStart.from_session!(organization, session) if organization
      FirstSetup.pro_started!(organization) if organization&.on_paid_plan?
      return
    end

    # A contractor paying us under a contract (see ContractPaymentCheckout).
    if metadata["contract_payment_id"].present?
      handle_contract_payment_completed(session, metadata)
      return
    end

    # Anyone paying an invoice on its page (see InvoiceCheckout).
    if metadata["invoice_id"].present?
      invoice = Invoice.standalone.find_by(id: metadata["invoice_id"])
      InvoiceCollection.settle!(invoice, session) if invoice
      return
    end

    course_offering_id = metadata["course_offering_id"]
    person_id = metadata["person_id"]

    # Only handle course registration checkout sessions
    return unless course_offering_id.present? && person_id.present?

    offering = CourseOffering.find_by(id: course_offering_id)
    return unless offering

    person = Person.find_by(id: person_id)
    return unless person

    # Idempotent: skip if already confirmed for this checkout session
    existing = CourseRegistration.find_by(stripe_checkout_session_id: session.id)
    return if existing&.confirmed?

    # Create the confirmed registration
    registration = offering.course_registrations.create!(
      person: person,
      user: User.find_by(id: metadata["user_id"]),
      status: :confirmed,
      amount_cents: metadata["amount_cents"].to_i,
      tax_cents: metadata["tax_cents"].to_i,
      currency: metadata["currency"] || "usd",
      registered_at: Time.current,
      paid_at: Time.current,
      stripe_checkout_session_id: session.id,
      stripe_payment_intent_id: session.payment_intent,
      **CoursePricing.absorbed_attributes(base_cents: metadata["amount_cents"].to_i, tax_cents: metadata["tax_cents"].to_i)
    )
    CourseTax.record!(registration)

    # Fetch actual Stripe fee from the charge's balance transaction
    registration.record_stripe_fee!

    # Add registrant to talent pool, send emails, etc.
    CourseRegistrationConfirmationJob.perform_later(registration.id)
  rescue ActiveRecord::RecordNotUnique
    # Success page beat us to it — that's fine, it's already confirmed
    Rails.logger.info "Course registration already created for session #{session.id}"
  end

  # A bank debit that bounced: nothing was settled for it, so the payment
  # simply stays due and the payer can pay again.
  def handle_checkout_async_failed(session)
    Rails.logger.warn("[StripeWebhooks] checkout #{session.id} bank payment failed; " \
                      "contract_payment_id=#{session.metadata["contract_payment_id"].inspect} stays unpaid")
  end

  # A course paid on our own checkout page (My::CourseCheckoutsController).
  # The done page usually settles first; this is idempotent either way.
  def handle_course_registration_payment(intent, event_type)
    return unless event_type == "payment_intent.succeeded"

    registration = CourseRegistration.find_by(id: intent.metadata["course_registration_id"])
    return unless registration

    CourseCheckoutSettlement.settle!(registration, payment_intent_id: intent.id, charge_id: intent.latest_charge, paid_cents: intent.amount)
  rescue CourseCheckoutSettlement::Error => e
    Rails.logger.warn("[StripeWebhooks] course registration #{registration&.id}: #{e.message}")
  end

  # Money owed to an organization under a contract, paid through the public pay
  # link. Settling also queues the org's remittance; it's idempotent, so this
  # racing the success page is fine.
  def handle_contract_payment_completed(session, metadata)
    payment = ContractPayment.find_by(id: metadata["contract_payment_id"])
    return unless payment

    ContractPaymentCollection.settle!(payment, session)
  end

  def handle_charge_refunded(charge)
    # Find registration by payment intent
    registration = CourseRegistration.find_by(stripe_payment_intent_id: charge.payment_intent)
    return unless registration
    return if registration.refunded? # Idempotent

    registration.refund!(refunded_cents: charge.amount_refunded.to_i.positive? ? charge.amount_refunded.to_i : nil)
    CourseRegistrationMailer.refunded(registration, amount_cents: charge.amount_refunded.to_i).deliver_later
  end
end
