# frozen_string_literal: true

module Ticketing
  # A season or a multi-show pass paid over time (the 1.7 plan's §7).
  #
  #   choices      what a checkout offers: 2 payments, 4 payments, or Monthly,
  #                from what the organization and the pass allow, and only
  #                while there's time. Equal payments, the first at checkout,
  #                the rest a month apart, the last due 7 days before the
  #                first date.
  #   choose!      the buyer's choice, kept as a pending plan with every
  #                payment; agree! keeps the box they checked as proof.
  #   first_paid!  the first payment arrived: the card is saved, the seats
  #                are held (the checkout stays open until the day it must
  #                be paid off), and a pass's first credits arrive.
  #   run!         daily: reminders 3 days before each payment, each payment
  #                on its day, three tries over 7 days, and a plan not paid
  #                off by its day ended.
  #   pay_rest!    the buyer pays what's left in one charge.
  #   paid_off!    the last payment: the tickets are issued and the sale is
  #                recorded as a sale.
  #   end_unpaid!  the seats go back on sale, and what was paid is refunded,
  #                less card processing, or kept, by the organization's
  #                setting.
  #   date_canceled!  a date canceled while its seats are held: the date
  #                comes off what's left to pay (SeatPayments::DateCanceled).
  #
  # The organization's owner, managers, and anyone whose role gives them
  # Ticketing are notified (a notification, never an email) when a payment's
  # third try fails and when a plan ends unpaid by its day.
  #
  # The fees: the sale keeps the 50 cents per ticket and the card processing
  # it has paid in full, and each payment after the first adds 50 cents and
  # its own card processing, paid the way the fees are set. The payments
  # share it all equally.
  #
  # The money: each payment is its own charge, its own OrgCashEntry
  # ("seat_payment") and its own entry in Books. While seats are held it
  # waits in "Payments on seats held"; the last payment records the sale.
  # A pass with credits (a punch card, a season pass, a season whose
  # subscribers choose their dates) holds no seats: each payment purchases
  # its share of the credits, so its money goes straight to "Pass credits
  # not yet used", and a plan that ends unpaid keeps the credits paid for.
  #
  # Nothing is ever owed.
  class SeatPayments
    class Error < StandardError; end

    # Refunding across the plan's charges found less than was asked for.
    class RefundShort < Stripe::StripeError; end

    KIND = "over_time"
    DAYS_BEFORE_FIRST_DATE = 7
    REMIND_DAYS = 3
    CHOICES = %w[2 4 monthly].freeze
    NUMBERS = %w[zero one two three four five six seven eight nine ten eleven twelve].freeze

    Line = Data.define(:position, :due_on, :total_cents, :tax_cents, :platform_fee_cents, :processing_cents, :buyer_fee_cents, :org_net_cents)

    Choice = Data.define(:key, :lines) do
      def count = lines.size
      def total_cents = lines.sum(&:total_cents)
      def label = key == "monthly" ? "Monthly" : "#{count} payments"
    end

    def self.money(cents) = ActiveSupport::NumberHelper.number_to_currency(cents / 100.0)
    # "$150" in a sentence, "$150.50" when there are cents.
    def self.sentence_money(cents) = (cents % 100).zero? ? "$#{ActiveSupport::NumberHelper.number_to_delimited(cents / 100)}" : money(cents)
    def self.day(date) = date.strftime("%B %-d, %Y")
    def self.count_words(count) = NUMBERS[count] || count.to_s

    def self.zone(organization) = Time.find_zone(organization.time_zone.presence) || Time.find_zone(TimeZones.default) || Time.zone
    def self.today_for(organization) = zone(organization).today

    def self.scope(organization) = TicketPaymentPlan.where(organization_id: organization.id, kind: KIND)
    def self.plans_for(purchase) = TicketPaymentPlan.where(kind: KIND, subject_type: "TicketPurchase", subject_id: purchase.id)

    # The plan on a purchase: the one under way or finished, else the one
    # chosen at a checkout that isn't paid yet.
    def self.plan_for(purchase)
      return nil unless purchase

      plans = plans_for(purchase).includes(:payments).to_a
      plans.find { |plan| plan.status != "pending" } || plans.first
    end

    # The orders a plan still pays off: a date canceled while its seats were
    # held is no longer one of them (DateCanceled).
    def self.standing(purchase) = purchase.ticket_orders.reject { |order| order.status == "canceled" }

    # The orders on these dates whose seats are held while payments are under way.
    def self.held_orders(listing_ids)
      under_way = TicketPaymentPlan.where(kind: KIND, status: "active", subject_type: "TicketPurchase").select(:subject_id)
      TicketOrder.where(ticket_listing_id: listing_ids, status: "pending", ticket_purchase_id: under_way)
    end

    # Dates canceled while their seats are held on payments: one purchase's
    # held orders on them, taken together.
    def self.date_canceled!(orders, by: nil) = DateCanceled.call(orders, by: by)

    # ---- What a checkout offers ----

    # The season or pass a checkout is for.
    def self.pass_for(purchase)
      purchase.ticket_pass_holdings.first&.ticket_pass || purchase.ticket_subscriptions.first&.ticket_pass ||
        Ticket.where(ticket_order_id: purchase.ticket_orders.select(:id)).where.not(ticket_pass_id: nil).first&.ticket_pass
    end

    # Credits, not seats: a punch card, a season pass, or a season whose
    # subscribers choose their dates.
    def self.credits?(purchase) = purchase.ticket_pass_holdings.any?

    # Any of "2", "4", "monthly": what the pass chooses for itself, within
    # what the settings page allows.
    def self.allowed(pass, profile = TicketingProfile.for(pass.organization))
      return [] unless pass && profile.pay_over_time && Patrons.for?(pass.organization)

      CHOICES & profile.pay_over_time_choices & (pass.pay_over_time_choices || profile.pay_over_time_choices)
    end

    def self.eligible?(purchase)
      purchase.pending? && !purchase.hold_expired? && purchase.total_cents.positive? && purchase.channel == "online" &&
        purchase.ticket_memberships.none? && purchase.ticket_donations.where(status: "pending").none? &&
        purchase.ticket_gift_certificate_id.nil? && purchase.gift_certificate_cents.to_i.zero?
    end

    # The first date: a season's or a pass's first show. A pass with credits
    # has no date of its own, so the day it ends stands in.
    def self.first_date(purchase)
      organization = purchase.organization
      orders = purchase.ticket_orders.includes(ticket_listing: :show).to_a
      return orders.map { |order| order.ticket_listing.show.date_and_time.in_time_zone(zone(organization)).to_date }.min if orders.any?

      holding = purchase.ticket_pass_holdings.first
      return nil unless holding

      pass = holding.ticket_pass
      first = pass.subscription? ? Subscriptions.choice_listings(pass).filter_map { |listing| listing.starts_at&.in_time_zone(zone(organization))&.to_date }.min : nil
      first || holding.ends_on
    end

    # The day it must be paid off by.
    def self.deadline(purchase)
      first = first_date(purchase)
      first && first - DAYS_BEFORE_FIRST_DATE
    end

    def self.choices(purchase, today: today_for(purchase.organization))
      pass = pass_for(purchase)
      return [] unless pass && eligible?(purchase)

      keys = allowed(pass)
      last = deadline(purchase)
      return [] if keys.empty? || last.nil?

      months = (1..36).take_while { |k| (today >> k) <= last }.size
      counts = []
      counts << [ "2", 2 ] if keys.include?("2") && months >= 1
      counts << [ "4", 4 ] if keys.include?("4") && months >= 3
      counts << [ "monthly", months + 1 ] if keys.include?("monthly") && months >= 1 && counts.none? { |_, count| count == months + 1 }
      counts.map { |key, count| Choice.new(key: key, lines: lines(purchase, count, today: today)) }
    end

    # Equal payments that add up to the sale, each with its own fees.
    def self.lines(purchase, count, today: today_for(purchase.organization))
      base = purchase.total_cents - purchase.buyer_fee_cents
      platform = purchase.platform_fee_cents + (TicketPricing::PLATFORM_FEE_CENTS * (count - 1))
      bases = TicketPricing.share(base, Array.new(count, 1))
      platforms = TicketPricing.share(platform, Array.new(count, 1))
      tax_left = purchase.tax_cents
      (0...count).map do |index|
        tax = [ tax_left, bases[index] ].min
        tax_left -= tax
        line(index + 1, today >> index, bases[index], platforms[index], tax, buyer_pays: purchase.buyer_fee_cents.positive?)
      end
    end

    def self.line(position, due_on, base, platform, tax, buyer_pays:)
      total = buyer_pays ? TicketPricing.gross_up(base + platform) : base
      processing = TicketPricing.processing_cents(total)
      Line.new(position: position, due_on: due_on, total_cents: total, tax_cents: tax, platform_fee_cents: platform, processing_cents: processing,
               buyer_fee_cents: total - base, org_net_cents: total - processing - platform)
    end

    # ---- At checkout ----

    # The buyer's choice: "full", or one of the choices offered. The pending
    # plan holds every payment as the page showed it.
    def self.choose!(purchase, key, today: today_for(purchase.organization))
      plans_for(purchase).where(status: "pending").destroy_all
      return nil if key.to_s == "full" || key.blank?

      choice = choices(purchase, today: today).find { |one| one.key == key.to_s }
      raise Error, "That way to pay isn't offered for this checkout anymore. Choose again." unless choice

      TicketPaymentPlan.transaction do
        plan = TicketPaymentPlan.create!(organization: purchase.organization, subject: purchase, kind: KIND, status: "pending",
                                         payments_count: choice.count, amount_cents: choice.lines.first.total_cents, next_due_on: choice.lines.first.due_on,
                                         last_due_on: deadline(purchase), unpaid: TicketingProfile.for(purchase.organization).pay_over_time_unpaid,
                                         consent: { "choice" => choice.key })
        choice.lines.each do |one|
          plan.payments.create!(organization: plan.organization, position: one.position, due_on: one.due_on, amount_cents: one.total_cents, tax_cents: one.tax_cents,
                                platform_fee_cents: one.platform_fee_cents, processing_cents: one.processing_cents, buyer_fee_cents: one.buyer_fee_cents,
                                total_cents: one.total_cents, org_net_cents: one.org_net_cents)
        end
        plan
      end
    end

    # The plan chosen at a checkout that isn't paid yet, still true to the
    # checkout: one whose total moved since is worked out again.
    def self.pending_plan(purchase)
      plan = plans_for(purchase).includes(:payments).find_by(status: "pending")
      return nil unless plan
      return plan if eligible?(purchase) && plan.payments.sum { |payment| payment.total_cents - payment.buyer_fee_cents } == purchase.total_cents - purchase.buyer_fee_cents &&
                     plan.payments.first&.due_on == today_for(purchase.organization)

      choose!(purchase, plan.consent["choice"])
    rescue Error
      nil
    end

    # What the card pays today.
    def self.due_now_cents(purchase)
      pending_plan(purchase)&.payments&.first&.total_cents || purchase.card_cents
    end

    # The words beside the unchecked box.
    def self.consent_words(plan)
      "I agree to these #{count_words(plan.payments_count)} payments on the card I pay with today."
    end

    # What the buyer reads before the first payment: what happens if it
    # isn't paid off.
    def self.unpaid_words(plan)
      by = day(plan.last_due_on)
      if credits?(plan.subject)
        "Your credits arrive with each payment, a share at a time. If a payment isn't made by #{by}, the payments stop, you keep the credits you've paid for, and the rest don't arrive."
      elsif plan.unpaid == "keep"
        "Your seats are held today, and your tickets arrive with the last payment. If it isn't paid off by #{by}, your seats are released and what you paid isn't refunded."
      else
        "Your seats are held today, and your tickets arrive with the last payment. If it isn't paid off by #{by}, your seats are released and what you paid is refunded, less card processing."
      end
    end

    # "A payment each month until your first show, with no interest."
    def self.schedule_words(plan)
      first = plan.consent["choice"] == "monthly" ? "A payment each month until #{credits?(plan.subject) ? 'it is paid off' : 'your first show'}" : "#{plan.payments_count} payments, a month apart"
      "#{first}, with no interest. We'll remind you #{REMIND_DAYS} days before each one."
    end

    # At Pay: the box the buyer checked, kept as written with every payment
    # and what happens if it isn't paid off. Returns an error's words, or nil.
    def self.agree!(plan, agreed:, email:, name:, request: nil)
      return "Check the box to agree to the payments, or choose Pay in full." unless agreed

      plan.update!(email: email, name: name,
                   consent: plan.consent.merge("words" => consent_words(plan), "unpaid_words" => unpaid_words(plan),
                                               "payments" => plan.payments.map { |payment| [ payment.due_on.iso8601, payment.total_cents ] },
                                               "at" => Time.current.iso8601, "ip" => request&.remote_ip, "browser" => request&.user_agent.to_s.first(300),
                                               "email" => email, "name" => name))
      nil
    end

    # The card is saved as it pays: on the patron's own customer record.
    def self.intent_params(plan)
      patron = Patrons.attach!(plan.organization, email: plan.email, name: plan.name)
      return {} unless patron

      plan.update!(patron: patron)
      { customer: SavedCards.customer_for!(patron), setup_future_usage: "off_session" }
    end

    # ---- The first payment ----

    # Called from TicketPurchaseSettlement for a purchase with a plan, by the
    # webhook and by the buyer's return: only the first call does anything.
    def self.first_paid!(purchase, payment_intent_id: nil, charge_id: nil, amount_cents: nil)
      plan = nil
      go = false
      purchase.with_lock do
        plan = plans_for(purchase).includes(:payments).find_by(status: "pending")
        next unless plan && purchase.status.in?(%w[pending expired])

        first = plan.payments.first
        orders = purchase.ticket_orders.to_a
        late = purchase.hold_expired? || purchase.status == "expired"
        gone = late && orders.any? { |order| order.status.in?(%w[pending expired]) && !TicketOrderSettlement.seats_still_free?(order) }
        if gone || (amount_cents && amount_cents != first.total_cents)
          refund_first!(purchase, plan, payment_intent_id)
          next
        end

        until_time = (plan.last_due_on + 2).in_time_zone(zone(purchase.organization)).beginning_of_day
        now = Time.current
        purchase.update!(status: "pending", expires_at: until_time, stripe_payment_intent_id: payment_intent_id || purchase.stripe_payment_intent_id,
                         stripe_charge_id: charge_id || purchase.stripe_charge_id)
        orders.each do |order|
          order.update!(status: "pending", expires_at: until_time)
          order.tickets.where(status: "void").update_all(status: "reserved", updated_at: now) if late
          # Seats this checkout borrowed from a hold (a renewal's) are its own now.
          TicketSeatHoldSeat.sold!(order.ticket_listing_id, order.tickets.where.not(seat_id: nil).pluck(:seat_id))
          # Sales tax on the whole sale is owed from the day the sale is made.
          TaxLine.where(taxable_type: "Ticket", taxable_id: order.tickets.select(:id)).update_all(sale_date: now.to_date)
        end
        go = true
      end
      return purchase unless go

      started!(plan, purchase, payment_intent_id || purchase.stripe_payment_intent_id, charge_id)
      purchase
    end

    def self.started!(plan, purchase, intent_id, charge_id)
      now = Time.current
      patron = plan.patron || Patrons.attach!(plan.organization, email: plan.email, name: plan.name)
      begin
        SavedCards.remember_from_intent!(patron, intent_id) if patron && intent_id.present?
      rescue Stripe::StripeError => e
        Rails.logger.error("[SeatPayments] plan #{plan.id}: couldn't keep the card: #{e.message}")
      end
      first = plan.payments.first
      plan.transaction do
        plan.update!(status: "active", patron: patron, consent: plan.consent.merge("card" => SavedCards.words(patron)))
        first.update!(status: "paid", paid_at: now, stripe_payment_intent_id: intent_id, stripe_charge_id: charge_id, tries: 1, last_tried_at: now,
                      stripe_fee_cents: stripe_fee(intent_id))
        purchase.ticket_pass_holdings.each do |holding|
          holding.update!(status: "active", paid_at: now)
          TaxLine.where(taxable: holding).update_all(sale_date: now.to_date)
        end
        subscribe!(purchase, now)
        money_in!(first)
        arrived!(plan)
      end
      if credits?(purchase)
        TicketPassConfirmationJob.perform_later(purchase.id)
        FollowTicketBuyerJob.perform_later(purchase_id: purchase.id)
      end
      TicketSeatPaymentMailer.started(plan).deliver_later if plan.email.present?
      plan
    end

    # The subscriber's standing starts with the first payment: their seats
    # are theirs, and last season's are let go. The welcome, which says
    # where the tickets are, waits for the last payment.
    def self.subscribe!(purchase, at)
      purchase.ticket_subscriptions.where(status: "pending").each do |subscription|
        order = purchase.ticket_orders.first
        holding = subscription.ticket_pass_holding
        subscription.update!(status: "active",
                             buyer_name: order&.buyer_name.presence || holding&.holder_name.presence || subscription.buyer_name,
                             buyer_email: order&.buyer_email.presence || holding&.holder_email.presence || subscription.buyer_email)
        if (old = subscription.renewed_from) && old.status.in?(%w[active renewal_open])
          old.update!(status: "renewed")
          old.seat_holds.each(&:release!)
        end
        next if subscription.buyer_email.blank?

        subscription.update!(follower: Follower.for!(subscription.organization, subscription.buyer_email, name: subscription.buyer_name, consented: false))
        # A subscriber who chooses their dates can start choosing with the credits they have.
        TicketSubscriptionMailer.welcome(subscription).deliver_later if subscription.chooses_dates?
      end
      at
    end

    # The money never left with no seats to hold or a wrong amount: it goes
    # back, and the checkout ends.
    def self.refund_first!(purchase, plan, payment_intent_id)
      intent_id = payment_intent_id || purchase.stripe_payment_intent_id
      Stripe::Refund.create({ payment_intent: intent_id }, { idempotency_key: "seat-payment-late-refund-#{purchase.id}" }) if intent_id
      now = Time.current
      plan.update!(status: "stopped", stopped_at: now)
      plan.payments.open.update_all(status: "canceled", updated_at: now)
      purchase.update!(status: "canceled", stripe_payment_intent_id: intent_id)
      purchase.ticket_orders.each do |order|
        order.update!(status: "canceled", canceled_at: now)
        order.tickets.update_all(status: "void", updated_at: now)
      end
      purchase.ticket_subscriptions.where(status: "pending").update_all(status: "canceled", updated_at: now)
      purchase.ticket_pass_holdings.where(status: "pending").update_all(status: "canceled", updated_at: now)
      Rails.logger.warn("[SeatPayments] purchase #{purchase.id}: the first payment couldn't be kept; refunded")
    end

    # ---- Each payment's money ----

    # Where a payment waits in Books: held while seats are held; a pass's
    # credits are purchased with each payment.
    def self.waiting_account(plan) = credits?(plan.subject) ? :pass_credits_unused : :payments_on_seats_held

    def self.base_cents(payment) = payment.total_cents - payment.buyer_fee_cents

    def self.words_for(payment)
      plan = payment.plan
      "#{pass_for(plan.subject)&.name || 'Payments'}, payment #{payment.position} of #{plan.payments_count}"
    end

    def self.money_in!(payment)
      plan = payment.plan
      OrgCashEntry.post!(organization: plan.organization, entry_type: "seat_payment", amount_cents: payment.org_net_cents, source: payment,
                         description: words_for(payment), occurred_at: payment.paid_at)
      LedgerPosting.post!(organization: plan.organization, source: payment, kind: "seat_payment", entry_date: payment.paid_at.to_date,
                          cash_date: payment.paid_at.to_date, memo: words_for(payment), lines: [
                            { account: :cocoscout_balance, amount_cents: payment.org_net_cents },
                            { account: :ticketing_fees, amount_cents: payment.platform_fee_cents + payment.processing_cents },
                            { account: :fees_paid_by_buyers, amount_cents: -payment.buyer_fee_cents },
                            { account: waiting_account(plan), amount_cents: -(base_cents(payment) - payment.tax_cents) },
                            { account: :tax_to_remit, amount_cents: -payment.tax_cents }
                          ])
      CocoScoutLedgerPoster.post_for!(payment)
    end

    # A pass's credits arrive a share with each payment: 4 payments on 8
    # credits is 2 with each, so the holder never has more than they've paid for.
    def self.arrived!(plan)
      paid = plan.payments.count { |payment| payment.status == "paid" }
      open = plan.payments.count { |payment| payment.status.in?(%w[due failed]) }
      plan.subject.ticket_pass_holdings.each do |holding|
        holding.update!(credits_arrived: open.zero? ? nil : holding.credits * paid / (paid + open))
      end
    end

    def self.stripe_fee(intent_or_id)
      intent = intent_or_id.is_a?(String) ? Stripe::PaymentIntent.retrieve({ id: intent_or_id, expand: [ "latest_charge.balance_transaction" ] }) : intent_or_id
      charge = intent&.latest_charge
      charge.respond_to?(:balance_transaction) && charge.balance_transaction.respond_to?(:fee) ? charge.balance_transaction.fee : nil
    rescue Stripe::StripeError => e
      Rails.logger.warn("[SeatPayments] couldn't read the card processor's fee: #{e.message}")
      nil
    end

    def self.charge_id(intent)
      charge = intent.latest_charge
      charge.respond_to?(:id) ? charge.id : charge
    end

    # ---- Daily ----

    def self.run!(today = Date.current)
      remind!(today)
      TicketPaymentPlan.active.where(kind: KIND).includes(:payments, :patron).find_each do |plan|
        next end_unpaid!(plan) if plan.last_due_on && today > plan.last_due_on

        plan.payments.select { |payment| payment.try_now?(today) }.each do |payment|
          charge!(payment, today: today)
          break unless plan.reload.active?
        end
      rescue StandardError => e
        raise if Rails.env.test?

        Rails.logger.error("[SeatPayments] plan #{plan.id}: #{e.class}: #{e.message}")
      end
      # A choice made at a checkout nobody paid for.
      TicketPaymentPlan.where(kind: KIND, status: "pending").where(created_at: ..2.days.ago).destroy_all
    end

    # 3 days before each payment, and it says again what happens if it
    # isn't paid off.
    def self.remind!(today = Date.current)
      TicketPaymentPlan.active.where(kind: KIND).where.not(email: [ nil, "" ]).includes(:payments).find_each do |plan|
        plan.payments.each do |payment|
          next unless payment.status == "due" && payment.reminders.zero? && (payment.due_on - today).to_i.between?(1, REMIND_DAYS)

          payment.update!(reminders: 1)
          TicketSeatPaymentMailer.reminder(plan, payment).deliver_later
        end
      end
    end

    # One try at one payment, with the buyer away.
    def self.charge!(payment, today: Date.current)
      plan = payment.plan
      return failed!(payment, "No card is saved.") unless card?(plan)

      intent = Stripe::PaymentIntent.create(
        { **charge_params(plan, payment.total_cents, words_for(payment)), off_session: true,
          metadata: { type: "ticket_plan_payment", ticket_plan_payment_id: payment.id, ticket_purchase_id: plan.subject_id, organization_id: plan.organization_id } },
        { idempotency_key: "seat-payment-#{payment.id}-#{today.iso8601}-try-#{payment.tries + 1}" }
      )
      return failed!(payment, "The bank needs #{plan.name.presence || 'the cardholder'} to confirm the payment.") unless intent.status == "succeeded"

      paid!(payment, intent)
    rescue Stripe::CardError => e
      failed!(payment, e.message)
    end

    def self.card?(plan) = plan.patron&.card_payment_method_id.present? && plan.patron.stripe_customer_id.present?

    def self.charge_params(plan, amount_cents, words)
      { amount: amount_cents, currency: "usd", customer: plan.patron.stripe_customer_id, payment_method: plan.patron.card_payment_method_id, confirm: true,
        description: "#{words} · #{plan.organization.name}".first(250), transfer_group: "org_#{plan.organization_id}",
        expand: [ "latest_charge.balance_transaction" ], **StatementDescriptor.params_for(plan.organization) }
    end

    def self.paid!(payment, intent)
      plan = payment.plan
      now = Time.current
      plan.transaction do
        payment.update!(status: "paid", paid_at: now, stripe_payment_intent_id: intent.id, stripe_charge_id: charge_id(intent),
                        tries: payment.tries + 1, last_tried_at: now, failure: nil, stripe_fee_cents: stripe_fee(intent))
        money_in!(payment)
        plan.payments.reset
        arrived!(plan)
        plan.update!(next_due_on: plan.next_payment&.due_on)
      end
      return paid_off!(plan) if plan.payments.none? { |one| one.status.in?(%w[due failed]) }

      TicketSeatPaymentMailer.receipt(plan, payment).deliver_later if plan.email.present?
      payment
    end

    def self.failed!(payment, reason)
      plan = payment.plan
      payment.update!(status: "failed", tries: payment.tries + 1, last_tried_at: Time.current, failure: reason.to_s.first(250))
      last = payment.tries >= TicketPlanPayment::MAX_TRIES
      TicketSeatPaymentMailer.failed(plan, payment, last: last).deliver_later if plan.email.present?
      # Once per payment, after the last try: it waits for the box office now.
      notify_team(plan, TicketSeatPaymentTemplates::MISSED_TEAM, amount: sentence_money(payment.total_cents)) if last
      payment
    end

    # ---- Pay the rest now ----

    # What's left as one payment: its fees are one payment's.
    def self.rest_line(plan, today: today_for(plan.organization))
      open = plan.payments.select { |payment| payment.status.in?(%w[due failed]) }
      return nil if open.empty?

      base = open.sum { |payment| base_cents(payment) }
      platform = open.sum(&:platform_fee_cents) - (TicketPricing::PLATFORM_FEE_CENTS * (open.size - 1))
      line(open.first.position, today, base, platform, open.sum(&:tax_cents), buyer_pays: open.any? { |payment| payment.buyer_fee_cents.positive? })
    end

    def self.pay_rest!(plan)
      raise Error, "These payments aren't under way." unless plan.active?

      rest = rest_line(plan)
      raise Error, "There's nothing left to pay." unless rest
      raise Error, "No card is saved. Change your card, then try again." unless card?(plan)

      open = plan.payments.select { |payment| payment.status.in?(%w[due failed]) }
      first = open.first
      words = "#{pass_for(plan.subject)&.name || 'Payments'}, the rest"
      intent = Stripe::PaymentIntent.create(
        { **charge_params(plan, rest.total_cents, words), off_session: true,
          metadata: { type: "ticket_plan_payment", ticket_plan_payment_id: first.id, ticket_purchase_id: plan.subject_id, organization_id: plan.organization_id } },
        { idempotency_key: "seat-payment-rest-#{plan.id}-#{open.map(&:id).join('-')}-#{rest.total_cents}" }
      )
      raise Error, "Your bank needs you to confirm this payment, which we can't request here. Change your card, then try again." unless intent.status == "succeeded"

      plan.transaction do
        open.drop(1).each { |payment| payment.update!(status: "canceled", failure: nil) }
        first.update!(due_on: rest.due_on, amount_cents: rest.total_cents, tax_cents: rest.tax_cents, platform_fee_cents: rest.platform_fee_cents,
                      processing_cents: rest.processing_cents, buyer_fee_cents: rest.buyer_fee_cents, total_cents: rest.total_cents, org_net_cents: rest.org_net_cents)
        plan.update!(payments_count: plan.payments_count - open.size + 1)
        plan.payments.reset
      end
      paid!(first, intent)
      plan.reload
    rescue Stripe::CardError => e
      raise Error, "That payment didn't go through: #{e.message} Change your card, then try again."
    end

    # ---- Paid off ----

    # The last payment: the tickets are issued, and the whole sale is
    # recorded as a sale.
    # quiet: the buyer is told another way (a date canceled left nothing to pay).
    def self.paid_off!(plan, quiet: false)
      purchase = plan.subject
      now = Time.current
      paid = plan.payments.select { |payment| payment.status == "paid" }
      orders = standing(purchase)
      plan.transaction do
        plan.update!(status: "paid_off", next_due_on: nil)
        spread!(purchase, paid)
        purchase.update!(status: "paid", paid_at: now, expires_at: nil)
      end
      orders.each { |order| TicketOrderSettlement.settle!(order, seats_checked: true, confirm: orders.size == 1, paid_over_time: true) }
      sale_entries!(plan, orders, paid)
      TicketPurchaseConfirmationJob.perform_later(purchase.id) if orders.size > 1
      purchase.ticket_subscriptions.each { |subscription| TicketSubscriptionMailer.welcome(subscription).deliver_later if subscription.buyer_email.present? && !subscription.chooses_dates? }
      purchase.ticket_pass_holdings.each { |holding| holding.update!(credits_arrived: nil) }
      SavedCards.forget_if_unused!(plan.patron)
      TicketSeatPaymentMailer.paid_off(plan).deliver_later if plan.email.present? && !quiet
      plan
    end

    # Each date's sale, out of what was held for it.
    def self.sale_entries!(plan, orders, paid)
      return if orders.empty?

      held = paid.sum { |payment| base_cents(payment) - payment.tax_cents }
      faces = orders.map do |order|
        included = TaxLine.where(taxable_type: "Ticket", taxable_id: order.tickets.select(:id), included: true).sum(:tax_cents)
        products = TicketOrderSettlement.product_face_cents(order)
        [ order.subtotal_cents - order.discount_cents - included - TicketOrderSettlement.product_face_with_included_tax(order), products ]
      end
      # A cent that rounding left over lands on the first date.
      faces[0][0] += held - faces.sum(&:sum)
      orders.zip(faces).each do |order, (face, products)|
        listing = order.ticket_listing
        dims = { show: listing.show, production: listing.production }
        LedgerPosting.post!(organization: order.organization, source: order, kind: "sale", entry_date: Date.current,
                            memo: "Ticket order #{order.code}, paid off", lines: [
                              { account: :payments_on_seats_held, amount_cents: face + products },
                              { account: :advance_ticket_sales, amount_cents: -face, **dims },
                              { account: :advance_product_sales, amount_cents: -products, **dims }
                            ])
      end
    end

    # What the payments really carried, shared onto each date's order or
    # each pass, so they add up to the charges: a refund later works from them.
    # of: how much of the sale the payments cover (a pass that keeps only
    # the credits paid for).
    def self.spread!(purchase, paid, of: 1)
      parts = standing(purchase) + purchase.ticket_pass_holdings.to_a
      return if parts.empty?

      bases = parts.map { |part| part.total_cents - part.buyer_fee_cents }
      bases = TicketPricing.share(paid.sum { |payment| base_cents(payment) }, bases) unless of == 1
      share = lambda do |field|
        weights = parts.map { |part| part.public_send(field) }
        TicketPricing.share(paid.sum { |payment| payment.public_send(field) }, weights.sum.zero? ? bases : weights)
      end
      platforms = share.call(:platform_fee_cents)
      processings = share.call(:processing_cents)
      buyer_fees = share.call(:buyer_fee_cents)
      parts.each_with_index do |part, index|
        total = bases[index] + buyer_fees[index]
        part.update!(platform_fee_cents: platforms[index], processing_cents: processings[index], buyer_fee_cents: buyer_fees[index],
                     total_cents: total, org_net_cents: total - processings[index] - platforms[index])
      end
      purchase.update!(platform_fee_cents: platforms.sum, processing_cents: processings.sum, buyer_fee_cents: buyer_fees.sum,
                       total_cents: parts.sum(&:total_cents), org_net_cents: parts.sum(&:org_net_cents))
    end

    # ---- Not paid off ----

    # The plan ends with payments still to make: by its day (run!), or by a
    # manager's End the plan. Seats go back on sale and the money follows
    # the organization's setting; a pass keeps the credits paid for.
    def self.end_unpaid!(plan, by: nil)
      return plan unless plan.active?

      purchase = plan.subject
      now = Time.current
      paid = plan.payments.select { |payment| payment.status == "paid" }
      keeps_credits = credits?(purchase) && purchase.ticket_pass_holdings.all? { |holding| holding.credits_here.positive? }
      plan.transaction do
        plan.update!(status: "ended_unpaid", stopped_at: now, stopped_by_id: by&.id, next_due_on: nil)
        plan.payments.select { |payment| payment.status.in?(%w[due failed]) }.each { |payment| payment.update!(status: "canceled") }
        keeps_credits ? keep_credits!(plan, purchase, paid) : release!(purchase, now)
      end
      unless keeps_credits
        paid.each { |payment| plan.unpaid == "keep" ? keep!(payment) : refund!(payment) }
        listing_ids = purchase.ticket_orders.pluck(:ticket_listing_id)
        listing_ids.each { |id| WaitlistOfferJob.perform_later(id) } if TicketWaitlistEntry.live.where(ticket_listing_id: listing_ids).exists?
      end
      SavedCards.forget_if_unused!(plan.patron)
      TicketSeatPaymentMailer.ended(plan).deliver_later if plan.email.present?
      # A manager who ended it knows; its day passing is news.
      notify_team(plan, TicketSeatPaymentTemplates::ENDED_TEAM, ended_words: ended_team_words(plan, keeps_credits)) unless by
      plan
    end

    # The seats go back on sale, and nothing that was held stands.
    def self.release!(purchase, at)
      tickets = Ticket.where(ticket_order_id: purchase.ticket_orders.select(:id), status: "reserved")
      ids = tickets.pluck(:id)
      tickets.update_all(status: "void", updated_at: at)
      WalletPasses.changed!(ids) if ids.any?
      purchase.expire!(at)
      purchase.ticket_subscriptions.where(status: %w[active renewal_open]).update_all(status: "canceled", updated_at: at)
      purchase.ticket_pass_holdings.where(status: "active").update_all(status: "canceled", updated_at: at)
    end

    # A pass keeps the credits its payments purchased: it becomes a smaller
    # pass, at what was paid, with the sales tax on that much.
    def self.keep_credits!(plan, purchase, paid)
      whole = plan.payments.reject { |payment| payment.status == "refunded" }.sum { |payment| base_cents(payment) }
      paid_base = paid.sum { |payment| base_cents(payment) }
      purchase.ticket_pass_holdings.each do |holding|
        holding.tax_lines.each do |tax_line|
          tax_line.update!(tax_cents: (tax_line.tax_cents * Rational(paid_base, whole)).round, base_cents: (tax_line.base_cents * Rational(paid_base, whole)).round)
        end
        holding.update!(credits: holding.credits_here, credits_arrived: nil, price_cents: (holding.price_cents * Rational(paid_base, whole)).round,
                        tax_cents: holding.tax_lines.sum(:tax_cents))
      end
      spread!(purchase, paid, of: Rational(paid_base, whole))
      purchase.update!(status: "paid", paid_at: paid.filter_map(&:paid_at).max || Time.current, expires_at: nil)
      # Sales tax on the whole sale was set aside from the first payment;
      # what's owed is the tax on what was paid for.
      set_aside = paid.sum(&:tax_cents)
      owed = purchase.ticket_pass_holdings.sum(:tax_cents)
      LedgerPosting.post!(organization: plan.organization, source: plan, kind: "ended_unpaid", entry_date: Date.current,
                          memo: "#{pass_for(purchase)&.name}: payments stopped, credits paid for kept", lines: [
                            { account: :tax_to_remit, amount_cents: set_aside - owed },
                            { account: :pass_credits_unused, amount_cents: -(set_aside - owed) }
                          ])
    end

    # Everything paid goes back, less card processing: the organization's
    # balance gives back what it got, and our 50 cents goes back too.
    def self.refund!(payment)
      plan = payment.plan
      amount = payment.total_cents - payment.processing_cents - payment.refunded_cents
      return payment unless amount.positive? && payment.stripe_payment_intent_id.present?

      debit = payment.org_net_cents
      OrgCashEntry.post!(organization: plan.organization, entry_type: "seat_payment_refund", amount_cents: -debit, source: payment,
                         description: "Refund, #{words_for(payment).downcase_first}")
      refund = Stripe::Refund.create({ payment_intent: payment.stripe_payment_intent_id, amount: amount, metadata: { ticket_plan_payment_id: payment.id } },
                                     { idempotency_key: "seat-payment-refund-#{payment.id}" })
      payment.update!(status: "refunded", refunded_cents: payment.refunded_cents + amount, ended_refund_cents: amount, ended_org_debit_cents: debit,
                      stripe_refund_ids: payment.stripe_refund_ids + [ refund.id ])
      LedgerPosting.post!(organization: plan.organization, source: payment, kind: "seat_payment_refund", entry_date: Date.current, cash_date: Date.current,
                          memo: "Refund, #{words_for(payment).downcase_first}", lines: [
                            { account: :cocoscout_balance, amount_cents: -debit },
                            { account: waiting_account(plan), amount_cents: base_cents(payment) - payment.tax_cents },
                            { account: :tax_to_remit, amount_cents: payment.tax_cents },
                            { account: :ticketing_fees, amount_cents: -payment.platform_fee_cents },
                            { account: :fees_paid_by_buyers, amount_cents: payment.buyer_fee_cents - payment.processing_cents }
                          ])
      CocoScoutLedgerPoster.post_for!(payment)
      payment
    rescue Stripe::StripeError => e
      OrgCashEntry.unpost!(source: payment, entry_type: "seat_payment_refund")
      payment.update!(failure: "The refund didn't go through: #{e.message}".first(250))
      Rails.logger.error("[SeatPayments] payment #{payment.id}: refund failed: #{e.message}")
      payment
    end

    # The organization keeps what was paid: it's income now, and no sales
    # tax is owed on a sale that wasn't made.
    def self.keep!(payment)
      plan = payment.plan
      LedgerPosting.post!(organization: plan.organization, source: payment, kind: "seat_payment_kept", entry_date: Date.current,
                          memo: "Kept, #{words_for(payment).downcase_first}", lines: [
                            { account: waiting_account(plan), amount_cents: base_cents(payment) - payment.tax_cents },
                            { account: :tax_to_remit, amount_cents: payment.tax_cents },
                            { account: :seat_payments_kept, amount_cents: -base_cents(payment) }
                          ])
      payment
    end

    # ---- For managers ----

    # "Wait for the payment": the card is tried again, up to three more
    # times, and the seats stay held until the day it must be paid off.
    def self.wait!(payment)
      raise Error, "That payment isn't waiting." unless payment.status == "failed" && payment.plan.active?

      payment.update!(status: "due", tries: 0, last_tried_at: nil)
      TicketSeatPaymentMailer.waiting(payment.plan, payment).deliver_later if payment.plan.email.present?
      payment
    end

    # A refund of tickets or a pass that was paid over time comes out of the
    # plan's charges, newest first. nil when the purchase wasn't paid that
    # way, and the caller refunds its one payment as before.
    def self.card_refund!(purchase, amount_cents, metadata:, key:)
      plan = purchase && plans_for(purchase).where(status: %w[paid_off ended_unpaid]).includes(:payments).first
      return nil unless plan

      left = amount_cents
      first = nil
      plan.payments.select { |payment| payment.status == "paid" }.sort_by { |payment| -payment.position }.each do |payment|
        take = [ payment.total_cents - payment.refunded_cents, left ].min
        next unless take.positive?

        refund = Stripe::Refund.create({ payment_intent: payment.stripe_payment_intent_id, amount: take, metadata: metadata }, { idempotency_key: "#{key}-#{payment.id}" })
        payment.update!(refunded_cents: payment.refunded_cents + take, stripe_refund_ids: payment.stripe_refund_ids + [ refund.id ])
        first ||= refund
        left -= take
      end
      raise RefundShort, "the payments made hold less than that" if left.positive?

      first
    end

    # The owner, the managers, and anyone whose role gives them Ticketing.
    def self.team(organization)
      ids = organization.organization_roles.pluck(:user_id) + [ organization.owner_id ]
      User.where(id: ids.compact.uniq).select { |user| OrganizationAccess.allows?(user, organization, :ticketing) }
    end

    # A notification to the team, opening Plans and renewals. One person's
    # failing never stops the others', or the payment's own work.
    def self.notify_team(plan, key, **more)
      organization = plan.organization
      path = Rails.application.routes.url_helpers.manage_ticket_plans_path
      variables = { person_name: plan.name.presence || plan.email.presence || "A buyer", pass_name: pass_for(plan.subject)&.name || "a season",
                    organization_name: organization.name, last_day: day(plan.last_due_on), plans_url: path }.merge(more)
      team(organization).each do |user|
        Notifier.deliver(user: user, category: "ticketing_money", kind: key, template_key: key, path: path, organization: organization,
                         subject: plan, variables: variables)
      rescue StandardError => e
        Rails.logger.error("[SeatPayments] plan #{plan.id} #{key} to user #{user.id}: #{e.class}: #{e.message}")
      end
    rescue StandardError => e
      raise if Rails.env.test?

      Rails.logger.error("[SeatPayments] plan #{plan.id} #{key}: #{e.class}: #{e.message}")
    end

    # What became of the seats or credits and the money, from what was done.
    def self.ended_team_words(plan, keeps_credits)
      return "The credits already paid for stay on the pass, and nothing was refunded." if keeps_credits
      return "The seats are back on sale, and what was paid is kept, as the buyer agreed to at checkout." if plan.unpaid == "keep"

      refunded = plan.payments.sum(&:ended_refund_cents)
      words = "The seats are back on sale, and #{sentence_money(refunded)} went back to the card: what was paid, less card processing."
      plan.payments.any? { |payment| payment.status == "paid" } ? "#{words} A refund didn't go through, so part of what was paid hasn't gone back." : words
    end

    # How much of a plan's money in the balance waits on shows still to
    # come (TicketBalance): all of it while payments are under way; paid
    # off, the share of dates that haven't happened; a pass's until it ends.
    def self.held_fraction(plan)
      return 1 if plan.status == "active"

      purchase = plan.subject
      return 0 unless purchase

      holdings = purchase.ticket_pass_holdings.to_a
      return holdings.any? { |holding| !holding.status.in?(%w[ended canceled]) } ? 1 : 0 if holdings.any?
      return 0 unless plan.status == "paid_off"

      orders = purchase.ticket_orders.includes(:ticket_listing).select { |order| order.status.in?(%w[paid partially_refunded]) }
      total = orders.sum(&:org_net_cents)
      return 0 if total.zero?

      Rational(orders.reject { |order| order.ticket_listing.released_at }.sum(&:org_net_cents), total)
    end

    private_class_method :started!, :subscribe!, :refund_first!, :money_in!, :arrived!, :stripe_fee, :charge_id, :paid!, :failed!, :sale_entries!,
                         :spread!, :release!, :keep_credits!, :refund!, :keep!, :charge_params, :notify_team, :ended_team_words
  end
end
