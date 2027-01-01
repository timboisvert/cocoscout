# frozen_string_literal: true

module Ticketing
  class SeatPayments
    # A date canceled while its seats are held on payments (ShowChangePlan's
    # cancel; Ticketing::SeatPayments.date_canceled!). Dates of one plan that
    # are canceled together are taken together, so what's left is worked out
    # once. The canceling was the organization's doing, so the buyer never
    # pays for the date:
    #
    #   the seats    released, and the date's order ends as canceled. It's no
    #                longer part of what the plan pays off.
    #   what's owed  the date's share of the sale (that order's price and its
    #                sales tax) comes off the payments still to be made, the
    #                last one first. A payment that changes gets its fees
    #                worked out again; one that comes down to nothing is
    #                canceled, and its 50 cents with it. The 50 cents per
    #                ticket of the canceled date comes off too.
    #   a refund     when the payments made already hold more than the other
    #                dates cost, the difference goes back to the card out of
    #                the plan's charges, the newest first, with the fees the
    #                buyer paid on it. Our 50 cents on it goes back too; card
    #                processing on it stays the organization's cost, as it is
    #                when a paid order's date is canceled (TicketOrderRefund).
    #   paid off     when nothing is left to pay, the other dates' tickets
    #                are issued (paid_off!).
    #   the end      when it was the plan's only date, everything paid goes
    #                back and the plan stops.
    #
    # Books: one entry of its own, by the first canceled order ("seat_date_canceled"),
    # releases the sales tax set aside for the date and what was held for a
    # refund. A payment refunded in part becomes a smaller payment, so the
    # payments still add up to what the card was charged and kept.
    class DateCanceled
      # outcome: :reduced (payments go on, smaller), :paid_off, or :ended.
      # off_cents: what came off the payments still to be made.
      # left: the payments still to be made, as [day, cents].
      Result = Data.define(:plan, :orders, :outcome, :off_cents, :refund_cents, :left)

      Kept = Struct.new(:payment, :base, :platform)
      Back = Struct.new(:payment, :base, :cents, :waived, :full, :stripe_id)

      KIND = "seat_date_canceled"
      FEE = TicketPricing::PLATFORM_FEE_CENTS

      def self.call(orders, by: nil) = new(Array(orders), by: by).call

      attr_reader :orders, :purchase, :plan, :by

      # orders: one purchase's held orders on the canceled dates.
      def initialize(orders, by: nil)
        @orders = orders
        @by = by
        @purchase = orders.first&.ticket_purchase
        @plan = purchase && SeatPayments.plans_for(purchase).includes(:payments).find_by(status: "active")
      end

      def call
        held = plan && orders.all? { |order| order.status == "pending" && order.ticket_purchase_id == purchase.id }
        raise Error, "These seats aren't held on payments anymore, so nothing was changed." unless held

        work_out
        refund_cards!
        ActiveRecord::Base.transaction { record! }
        finish!
      end

      private

      def base(payment) = payment.total_cents - payment.buyer_fee_cents
      def back_for(payment) = @backs.find { |back| back.payment.id == payment.id }

      # Everything that will change, before anything does.
      def work_out
        payments = plan.payments.to_a
        @paid = payments.select { |payment| payment.status == "paid" }
        @open = payments.select { |payment| payment.status.in?(%w[due failed]) }
        @standing = SeatPayments.standing(purchase).reject { |one| orders.map(&:id).include?(one.id) }
        @open_before = @open.sum(&:total_cents)
        @canceled = []
        @kept = []
        @backs = []
        @standing.empty? ? everything_back : share_off
        share_tax
      end

      # The plan's only date: no payment is left, and every one made goes back.
      def everything_back
        @canceled = @open
        @backs = @paid.map { |payment| Back.new(payment, base(payment), payment.total_cents - payment.refunded_cents, payment.platform_fee_cents, true) }
      end

      # The date's share, off the last payments first; what the payments
      # still to be made can't carry comes back out of the ones made.
      def share_off
        left = orders.sum { |order| order.total_cents - order.buyer_fee_cents }
        fees = orders.sum(&:platform_fee_cents)
        @open.sort_by { |payment| -payment.position }.each do |payment|
          take = [ base(payment), left ].min
          left -= take
          # Above a payment's own 50 cents is its share of the tickets' 50 cents.
          spare = [ payment.platform_fee_cents - FEE, 0 ].max
          if take == base(payment)
            @canceled << payment
            fees = [ fees - spare, 0 ].max
          else
            cut = [ fees, spare ].min
            fees -= cut
            @kept.unshift(Kept.new(payment, base(payment) - take, payment.platform_fee_cents - cut))
          end
        end
        @paid.sort_by { |payment| -payment.position }.each do |payment|
          break unless left.positive?

          take = [ base(payment), left ].min
          left -= take
          full = take == base(payment)
          part = Rational(take, base(payment))
          @backs << Back.new(payment, take, full ? payment.total_cents - payment.refunded_cents : (payment.total_cents * part).round,
                             full ? payment.platform_fee_cents : (payment.platform_fee_cents * part).round, full)
        end
        raise Error, "The payments don't add up to the canceled dates' price, so nothing was changed." if left.positive?
      end

      # Sales tax on the dates still standing, on the payments made first (it
      # was set aside from the first payments), then on the ones to come.
      def share_tax
        total = (@paid + @open).sum(&:tax_cents)
        after = @standing.empty? ? 0 : [ total - orders.sum(&:tax_cents), 0 ].max
        @survivors = @paid.reject { |payment| back_for(payment)&.full }
        aside = @kept.empty? ? after : [ @survivors.sum(&:tax_cents), after ].min
        @tax = {}
        @survivors.each do |payment|
          @tax[payment.id] = [ aside, base(payment) - back_for(payment)&.base.to_i ].min
          aside -= @tax[payment.id]
        end
        rest = after - @survivors.sum { |payment| @tax[payment.id] }
        @kept.each do |kept|
          @tax[kept.payment.id] = [ rest, kept.base ].min
          rest -= @tax[kept.payment.id]
        end
        @tax_released = @paid.sum(&:tax_cents) - @survivors.sum { |payment| @tax[payment.id] }
      end

      # The card first: a refund that doesn't go through changes nothing.
      def refund_cards!
        @backs.each do |back|
          payment = back.payment
          raise Error, "A payment has no charge to refund, so nothing was changed." if payment.stripe_payment_intent_id.blank?

          refund = Stripe::Refund.create(
            { payment_intent: payment.stripe_payment_intent_id, amount: back.cents, metadata: { ticket_plan_payment_id: payment.id, ticket_order_id: orders.first.id } },
            { idempotency_key: "seat-date-canceled-#{orders.map(&:id).join('-')}-#{payment.id}" }
          )
          back.stripe_id = refund.id
        end
      rescue Stripe::StripeError => e
        raise Error, "The card processor couldn't refund it, so nothing was changed: #{e.message}"
      end

      def record!
        now = Time.current
        organization = plan.organization
        words = @backs.to_h { |back| [ back.payment.id, "Refund, #{SeatPayments.words_for(back.payment).downcase_first}: a date was canceled" ] }
        pass = SeatPayments.pass_for(purchase)&.name

        ticket_ids = Ticket.where(ticket_order_id: orders.map(&:id), status: "reserved").pluck(:id)
        Ticket.where(id: ticket_ids).update_all(status: "void", updated_at: now)
        TicketOrderItem.where(ticket_order_id: orders.map(&:id), status: "reserved").update_all(status: "void", updated_at: now)
        WalletPasses.changed!(ticket_ids) if ticket_ids.any?
        orders.each { |order| order.update!(status: "canceled", canceled_at: now, expires_at: now) }

        @canceled.each { |payment| payment.update!(status: "canceled", failure: nil) }
        buyer_pays = plan.payments.any? { |payment| payment.buyer_fee_cents.positive? }
        @kept.each do |kept|
          payment = kept.payment
          next payment.update!(tax_cents: @tax[payment.id]) if kept.base == base(payment) && kept.platform == payment.platform_fee_cents

          one = SeatPayments.line(payment.position, payment.due_on, kept.base, kept.platform, @tax[payment.id], buyer_pays: buyer_pays)
          payment.update!(amount_cents: one.total_cents, tax_cents: one.tax_cents, platform_fee_cents: one.platform_fee_cents, processing_cents: one.processing_cents,
                          buyer_fee_cents: one.buyer_fee_cents, total_cents: one.total_cents, org_net_cents: one.org_net_cents)
        end
        lines = book_lines
        @backs.each { |back| gave_back!(back, words[back.payment.id]) }
        (@survivors - @backs.map(&:payment)).each { |payment| payment.update!(tax_cents: @tax[payment.id]) }

        plan.payments.reset
        plan.update!(payments_count: plan.payments.count { |payment| payment.status != "canceled" }, next_due_on: plan.next_payment&.due_on,
                     consent: plan.consent.merge("dates_canceled" => Array(plan.consent["dates_canceled"]) + [ note(now) ]))
        LedgerPosting.post!(organization: organization, source: orders.first, kind: KIND, entry_date: now.to_date, cash_date: (now.to_date if @backs.any?),
                            memo: "#{pass || 'Payments'}: #{orders.one? ? 'a date was' : 'dates were'} canceled, #{'order'.pluralize(orders.size)} #{orders.map(&:code).to_sentence}",
                            lines: lines)
        ended!(now) if @standing.empty?
      end

      # Read before the payments change: what leaves the balance, what was
      # held for it, the sales tax set aside, the buyer's fees, and our 50 cents.
      def book_lines
        [ { account: :cocoscout_balance, amount_cents: -@backs.sum { |back| back.cents - back.waived } },
          { account: SeatPayments.waiting_account(plan), amount_cents: @backs.sum(&:base) - @tax_released },
          { account: :tax_to_remit, amount_cents: @tax_released },
          { account: :fees_paid_by_buyers, amount_cents: @backs.sum { |back| back.cents - back.base } },
          { account: :ticketing_fees, amount_cents: -@backs.sum(&:waived) } ]
      end

      # A payment that went back whole reads refunded; one that went back in
      # part is a smaller payment from here on. Card processing on what went
      # back stays with the payment: the organization's cost.
      def gave_back!(back, words)
        payment = back.payment
        debit = back.cents - back.waived
        OrgCashEntry.post!(organization: plan.organization, entry_type: "seat_payment_refund", amount_cents: -debit, source: payment, description: words)
        ids = payment.stripe_refund_ids + [ back.stripe_id ]
        if back.full
          payment.update!(status: "refunded", refunded_cents: payment.refunded_cents + back.cents, ended_refund_cents: back.cents,
                          ended_org_debit_cents: debit, stripe_refund_ids: ids)
        else
          total = payment.total_cents - back.cents
          kept = base(payment) - back.base
          platform = payment.platform_fee_cents - back.waived
          payment.update!(amount_cents: total, total_cents: total, buyer_fee_cents: total - kept, platform_fee_cents: platform, tax_cents: @tax[payment.id],
                          org_net_cents: total - payment.processing_cents - platform, stripe_refund_ids: ids)
        end
      end

      # Kept with what the buyer agreed to: what changed it since, and why.
      def note(at)
        { "order_ids" => orders.map(&:id), "at" => at.iso8601, "by" => by&.id, "refunded_cents" => @backs.sum(&:cents),
          "payments" => plan.payments.reject { |payment| payment.status == "canceled" }.map { |payment| [ payment.due_on.iso8601, payment.total_cents, payment.status ] } }
      end

      def ended!(at)
        purchase.update!(status: "canceled", expires_at: at)
        purchase.ticket_subscriptions.where(status: %w[active renewal_open]).update_all(status: "canceled", updated_at: at)
        plan.update!(status: "stopped", stopped_at: at, stopped_by_id: by&.id, next_due_on: nil)
      end

      def finish!
        @backs.each { |back| CocoScoutLedgerPoster.post_for!(back.payment) }
        plan.reload
        left = plan.payments.select { |payment| payment.status.in?(%w[due failed]) }
        outcome = if @standing.empty? then :ended
        elsif left.empty? then :paid_off
        else :reduced
        end
        SeatPayments.paid_off!(plan, quiet: true) if outcome == :paid_off
        SavedCards.forget_if_unused!(plan.patron) if outcome == :ended
        Result.new(plan: plan, orders: orders, outcome: outcome, off_cents: @open_before - left.sum(&:total_cents), refund_cents: @backs.sum(&:cents),
                   left: left.map { |payment| [ payment.due_on, payment.total_cents ] })
      end
    end
  end
end
