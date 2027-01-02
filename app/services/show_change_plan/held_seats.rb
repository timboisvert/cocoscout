# frozen_string_literal: true

class ShowChangePlan
  # Buyers whose seats on the changing dates are held while a season or a
  # multi-show pass is paid over time (Ticketing::SeatPayments). Their orders
  # aren't paid yet and no ticket is issued, so they aren't among the plan's
  # buyers; this is what a date change does for them.
  #
  #   canceled  the seats are released and the date comes off what the buyer
  #             still owes, or is refunded when more was paid than the other
  #             dates cost (SeatPayments::DateCanceled). The buyer gets the
  #             cancel's own email, with what happened to the payments.
  #   moved     the seats stay held, on the date as it is now. The buyer gets
  #             the moved email in words true for seats that are held, and is
  #             warned when the last payment, which brings the tickets, is on
  #             or after the new date.
  module HeldSeats
    module_function

    Row = Data.define(:order, :plan, :seats) do
      def email = (order.buyer_email.presence || plan.email).to_s.strip.downcase.presence
      def name = plan.name.presence || order.buyer_name.presence || email || "A buyer"
      def show = order.ticket_listing.show
      def pass_name = Ticketing::SeatPayments.pass_for(plan.subject)&.name || "a season"
    end

    def rows(listing_ids)
      orders = Ticketing::SeatPayments.held_orders(listing_ids).includes(:tickets, ticket_listing: :show).order(:buyer_name, :id).to_a
      plans = TicketPaymentPlan.where(kind: Ticketing::SeatPayments::KIND, status: "active", subject_type: "TicketPurchase",
                                      subject_id: orders.map(&:ticket_purchase_id)).includes(:payments).index_by(&:subject_id)
      orders.filter_map do |order|
        plan = plans[order.ticket_purchase_id]
        plan && Row.new(order: order, plan: plan, seats: order.tickets.count { |ticket| ticket.status == "reserved" })
      end
    end

    def buyer_count(rows) = rows.map { |row| row.email || "order-#{row.order.id}" }.uniq.size
    def emails(rows) = rows.filter_map(&:email).uniq

    def money(cents) = Ticketing::SeatPayments.sentence_money(cents)
    def day(date) = Ticketing::SeatPayments.day(date)

    # ---- Canceled -----------------------------------------------------------

    # One buyer's held orders on the canceled dates (one plan's rows), taken
    # together: what was done, or nil and the error when it couldn't be.
    def cancel!(rows, by:)
      [ Ticketing::SeatPayments.date_canceled!(rows.map(&:order), by: by), nil ]
    rescue StandardError => e
      Rails.logger.error("[HeldSeats] orders #{rows.map { |row| row.order.id }.join(', ')}: #{e.class}: #{e.message}")
      [ nil, e ]
    end

    # The cancel's own email (the manager's words), with what happened to
    # this buyer's payments where a paid order's refund would be.
    def email_canceled(change, result)
      order = result.orders.first
      return false if order.buyer_email.blank?

      draft = BuyerWords.draft(:cancel)
      TicketOrderMailer.date_change(order, subject: change.choice(:buyers_subject).presence || draft[:subject],
                                           body: change.choice(:buyers_body).presence || draft[:body],
                                           variables: canceled_variables(result)).deliver_later
      true
    end

    def canceled_variables(result)
      orders = result.orders
      BuyerWords.common(orders.first, orders).merge(
        "dates" => orders.map { |order| BuyerWords.when_words(order.ticket_listing.show.date_and_time) }.uniq.to_sentence,
        "what_happens" => canceled_words(result)
      )
    end

    # What came off, what went back, and how the payments stand now.
    def canceled_words(result)
      off = result.off_cents
      back = result.refund_cents
      pass = Ticketing::SeatPayments.pass_for(result.plan.subject)&.name || "your season"
      held = "Your seats for #{result.orders.one? ? 'this date' : 'these dates'} were held on your payments for #{pass}"
      wait = "It can take 5 to 10 business days to show."
      case result.outcome
      when :ended
        [ "#{held}, so your payments have ended and you won't be charged again.",
          (back.positive? ? "Everything you paid, #{money(back)}, is on its way back to your card. #{wait}" : nil) ].compact.join(" ")
      when :paid_off
        [ "#{held}, so #{off.positive? ? "#{money(off)} came off what you had left to pay, and " : ''}nothing is left to pay.",
          (back.positive? ? "#{money(back)} is on its way back to your card. #{wait}" : nil),
          "Your tickets for your other dates are on their way in another email." ].compact.join(" ")
      else
        left = result.left.map { |due_on, cents| "#{money(cents)} on #{day(due_on)}" }
        "#{held}, so #{money(off)} came off what you have left to pay. " +
          (left.one? ? "You have 1 payment left: #{left.first}." : "Your payments left are #{left.to_sentence}.")
      end
    end

    # What the record page says was done, from every buyer's result.
    def canceled_detail(results, emailed:, failed:)
      buyers = results.size
      off = results.sum(&:off_cents)
      back = results.sum(&:refund_cents)
      parts = []
      if buyers.positive?
        money_words = [ (off.positive? ? "#{money(off)} came off what #{buyers == 1 ? 'the buyer owes' : 'they owe'}" : nil),
                        (back.positive? ? "#{money(back)} was refunded" : nil) ].compact
        parts << "#{buyers == 1 ? "1 buyer's" : "#{buyers} buyers'"} held seats released#{money_words.any? ? ": #{money_words.to_sentence}" : ''}" \
                 "#{emailed.positive? ? ", and #{buyers == 1 ? 'the buyer' : 'the buyers'} emailed" : ''}"
      end
      parts << "#{failed} #{failed == 1 ? "buyer's held seats" : "buyers' held seats"} couldn't be released" if failed.positive?
      parts.join("; ").upcase_first
    end

    # ---- Moved ----------------------------------------------------------------

    # The held orders on a moved date whose buyers were told something else.
    def moved_orders(listing)
      Ticketing::SeatPayments.held_orders(listing.id).where.not(buyer_email: nil).joins(ticket_listing: :show).where(TicketShowChange::CHANGED)
    end

    # The moved email for held seats: the manager's subject, and the
    # manager's words when they were edited, else the held draft.
    def moved_words(change)
      draft = BuyerWords.draft(:move)
      held = BuyerWords.draft(:move_held)
      edited = change.choice(:buyers_body).presence
      body = edited && edited.strip != draft[:body].strip ? edited.sub(TICKETS_WORK, SEATS_STAY) : held[:body]
      [ change.choice(:buyers_subject).presence || held[:subject], body ]
    end

    # The one sentence of the paid buyers' draft that isn't true for held seats.
    TICKETS_WORK = "Your tickets work as they are, so there's nothing you need to do."
    SEATS_STAY = "Your seats stay held, and your payments don't change."

    # One buyer's held rows on dates that moved. Read before the orders are
    # marked as told.
    def moved_variables(rows)
      orders = rows.map(&:order)
      told = orders.map { |order| TicketShowChange.variables(order) }
      lines = rows.zip(told).map do |row, words|
        [ "Your seats were held for #{words[:was]}. They're now held for #{words[:now]}.", late_words(row) ].compact.join(" ")
      end
      what = %w[date time place].select { |word| told.any? { |words| words[:what_changed].to_s.split(/\W+/).include?(word) } }
      BuyerWords.common(orders.first, orders).merge("what_changed" => what.to_sentence.presence || "time", "changes" => lines.uniq.join(" "))
    end

    # The day of the last payment still to be made, when it's on or after
    # the date: the tickets arrive with it, so they'd arrive too late.
    def late_day(row, starts = row.show.date_and_time)
      last = row.plan.payments.select { |payment| payment.status.in?(%w[due failed]) }.map(&:due_on).max
      last if last && last >= starts.in_time_zone(Ticketing::SeatPayments.zone(row.plan.organization)).to_date
    end

    def late_words(row)
      last = late_day(row)
      return nil unless last

      url = Rails.application.routes.url_helpers.tickets_account_url(org: TicketingProfile.for(row.plan.organization).slug, **TicketOrderMailer.url_options)
      "Your tickets arrive with your last payment, on #{day(last)}, which isn't before the new date. " \
        "To have your tickets in time, open your account and choose Pay the rest now: #{url}"
    end

    # For the manager, before and after a move.
    def late_warning(row, starts = row.show.date_and_time)
      last = late_day(row, starts)
      return nil unless last

      "#{row.name}'s last payment for #{row.pass_name} is due #{day(last)}, which isn't before the new date, and the tickets arrive with that payment"
    end
  end
end
