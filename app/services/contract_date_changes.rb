# frozen_string_literal: true

# Adding, removing and moving the dates on a contract, without touching the deal.
#
# The old path for this was the full amend wizard, which regenerated the whole
# payment schedule from the deal and so invented a second payment for any date
# that had already been settled. Changing a date should change that date and
# the money that depends on it — nothing else.
class ContractDateChanges
  class << self
    # A date that's been paid for, or is committed to a payout run, can only be
    # cancelled — never deleted. The show stays as a cancelled record, the money
    # that already moved stays put, and only still-pending payments drop off.
    def remove!(contract:, rental:)
      shows = shows_for(contract, rental)
      # A night people hold tickets for is kept the same way, cancelled: its
      # buyers are refunded from Ticketing, which flags it.
      settled = settled_for?(contract: contract, rental: rental, shows: shows) || tickets_held?(shows)
      label = rental.starts_at.strftime("%b %-d")

      dropped = drop_pending_payments!(contract, rental, shows)

      if settled
        # Cancel, keep the record: money that already moved has to stay
        # attributable to a real show. update! rather than update_all so the
        # contract-payment sync hook still sees it.
        shows.each do |show|
          # Pin the show's own span before the rental goes — without a
          # duration of its own it reads its end time off the rental, and
          # would lose it.
          show.duration_minutes ||= rental.effective_duration_minutes
          show.canceled = true
          show.save!
        end
      else
        Show.without_contract_payment_sync do
          shows.each(&:destroy!)
        end
      end

      # Either way the date is off the contract, so the room is free again. A
      # cancelled date that keeps its booking holds the space against everyone
      # else — the overlap check still counts it — and reads as confirmed on
      # the contract page, which is how this looked like nothing happened.
      rental.destroy!
      # A deal paid in a few payments no longer charges for this date.
      contract.settle_payment_plan!

      { label: label, settled: settled, dropped: dropped }
    end

    # Reschedule in place, everything by the same amount: the show keeps its
    # identity, so its cast, its staffing shifts and its payment all follow it
    # rather than being rebuilt.
    def move!(contract:, rental:, starts_at:, ends_at:)
      offset = starts_at - rental.starts_at
      retime!(contract: contract, rental: rental, starts_at: starts_at, ends_at: ends_at,
                                  event_starts_at: rental.event_starts_at && rental.event_starts_at + offset,
                                  event_ends_at: rental.event_ends_at && rental.event_ends_at + offset)
    end

    # A night has two times: the booking (when the room is held) and the show
    # inside it (when the curtain goes up), which may be its own. Set any of
    # the four; the same show moves to the new show time, so its ticket
    # buyers, cast, staffing and payments stay with it. Nil event times mean
    # the show runs the whole booking.
    def retime!(contract:, rental:, starts_at:, ends_at:, event_starts_at: nil, event_ends_at: nil)
      shows = shows_for(contract, rental)
      was_show_start = rental.effective_event_starts_at
      was_rental_start = rental.starts_at
      # Asked before the night moves: the question is about where it was.
      payments = movable_payments(contract, rental, shows)

      rental.update!(starts_at: starts_at, ends_at: ends_at, event_starts_at: event_starts_at, event_ends_at: event_ends_at)

      # The date's per-event services are keyed by when it starts, so they move
      # with it; left behind, the next amendment's Services step dropped them.
      move_service_dates!(contract, from: [ was_rental_start, was_show_start ].uniq, offset: starts_at - was_rental_start)

      offset = rental.effective_event_starts_at - was_show_start
      shows.each do |show|
        changes = { date_and_time: show.date_and_time + offset }
        changes[:duration_minutes] = rental.effective_duration_minutes if shows.one?
        show.update!(changes)
      end

      # The night's pending payments move with it, by the calendar days the
      # show moved (seconds across a clock change, Nov 1 to Nov 3, came to a
      # day short); paid ones are history and keep the date they were actually
      # settled on. "The night's" is the same question remove! asks: linked to
      # its show, or falling due on its date. Only the linked ones used to
      # move, so a fee nobody had linked stayed behind and went overdue on a
      # date with no show (Full Five Fridays' Nov 6, moved to Nov 20; Tim,
      # 2026-11-08).
      day_shift = (rental.effective_event_starts_at.to_date - was_show_start.to_date).to_i
      payments.each { |payment| redate_payment!(payment, payment.due_date + day_shift, also_from: was_show_start.to_date) }
      # A rehearsal charged by the hour and paid ahead costs its new length.
      contract.settle_payment_plan!

      starts_at.strftime("%b %-d")
    end

    # Put a pending payment on another date, and take what it says with it: a
    # name that carries its date ("Booth Tech — Jan 16, 2027", "Jan 16 — 50%
    # to them") and the date each folded service was billed for. Left alone,
    # a moved payment went on naming the day it was moved from.
    def redate_payment!(payment, to, also_from: nil)
      from = payment.due_date
      shift = (to - from).to_i
      return payment if shift.zero?

      moves = [ from, also_from ].compact.uniq.to_h { |date| [ date, date + shift ] }
      components = Array(payment.components).map do |component|
        billed_for = (Date.parse(component["billed_for"].to_s) rescue nil)
        moves.key?(billed_for) ? component.merge("billed_for" => moves[billed_for].to_s) : component
      end
      payment.update!(due_date: to, description: redated_text(payment.description, moves), components: components)
      payment
    end

    # `text` with each date in `moves` (old => new) written as the new one,
    # in the two shapes payment names use: "Jan 16, 2027" and "Jan 16".
    def redated_text(text, moves)
      return text if text.blank? || moves.empty?

      written = moves.each_with_object({}) do |(from, to), map|
        map[from.strftime("%b %-d, %Y")] = to.strftime("%b %-d, %Y")
        map[from.strftime("%b %-d")] = to.strftime("%b %-d")
      end
      # Longest first, so "Jan 16, 2027" is taken whole, and one pass, so a
      # date just written is never moved again.
      pattern = Regexp.union(written.keys.sort_by { |key| -key.length })
      text.gsub(/\b(?:#{pattern.source})(?!\d)/) { |match| written[match] }
    end

    # Every per-event service line (and a staged amendment's) on this contract
    # whose date started at one of `from` moves by `offset`.
    def move_service_dates!(contract, from:, offset:)
      return if offset.zero?

      data = contract.draft_data || {}
      shift = lambda do |lines|
        Array(lines).map do |line|
          next line unless line["per_event"] && line["events"].present?

          line.merge("events" => line["events"].map do |event|
            at = (Time.zone.parse(event["starts_at"].to_s) rescue nil)
            at && from.any? { |t| (t - at).abs < 60 } ? event.merge("starts_at" => (at + offset).iso8601) : event
          end)
        end
      end

      updated = data.merge("services" => shift.call(data["services"]))
      updated["amend"] = data["amend"].merge("services" => shift.call(data["amend"]["services"])) if data.dig("amend", "services")
      contract.update_columns(draft_data: updated) unless updated == data
    end

    # The four times from a night's fields (shared/_night_times_fields): the
    # booking's start and length, and the show's own start and end when
    # "Event runs at different times than rental" is on. Nil when nothing
    # would change.
    def times_from(rental, fields)
      fields = fields.respond_to?(:to_unsafe_h) ? fields.to_unsafe_h : (fields || {}).to_h
      fields = fields.stringify_keys
      starts_at = parse_time(fields["starts_at"]) || rental.starts_at
      hours = fields["duration"].to_s.strip.presence&.to_f
      # Whole minutes: the duration picker sends hours as a decimal (2.83 for
      # 2h 50m), and a few seconds off would read as a change nobody made.
      ends_at = hours&.positive? ? starts_at + (hours * 60).round.minutes : starts_at + (rental.ends_at - rental.starts_at)
      separate = fields["separate_event_time"].to_s == "1"
      times = { starts_at: starts_at, ends_at: ends_at,
                event_starts_at: (parse_time(fields["event_starts_at"]) if separate),
                event_ends_at: (parse_time(fields["event_ends_at"]) if separate) }
      changed?(rental, times) ? times : nil
    end

    # A move staged by Change the deal: the four times as stored, or the start
    # alone (moves staged before a night's show time could be set), which
    # shifts everything by the same amount.
    def staged_times(rental, value)
      if value.is_a?(Hash)
        times = value.to_h.stringify_keys.slice("starts_at", "ends_at", "event_starts_at", "event_ends_at")
                     .to_h { |key, at| [ key.to_sym, parse_time(at) ] }
        return nil unless times[:starts_at] && times[:ends_at]
      else
        starts_at = parse_time(value)
        return nil unless starts_at

        offset = starts_at - rental.starts_at
        times = { starts_at: starts_at, ends_at: rental.ends_at + offset,
                  event_starts_at: rental.event_starts_at && rental.event_starts_at + offset,
                  event_ends_at: rental.event_ends_at && rental.event_ends_at + offset }
      end
      changed?(rental, times) ? times : nil
    end

    def changed?(rental, times)
      times[:starts_at] != rental.starts_at || times[:ends_at] != rental.ends_at ||
        (times[:event_starts_at] || times[:starts_at]) != rental.effective_event_starts_at ||
        (times[:event_ends_at] || times[:ends_at]) != rental.effective_event_ends_at
    end

    def parse_time(value)
      return value if value.is_a?(Time) || value.is_a?(ActiveSupport::TimeWithZone)

      Time.zone.parse(value.to_s) if value.present?
    rescue ArgumentError
      nil
    end

    # Same night, different room. The contract names the venue, not the space —
    # we keep the right to move them — so this touches the booking and the show
    # sitting in it and nothing else: no payments, no version, no re-signature.
    #
    # location_space_id nil means the whole venue.
    def change_space!(contract:, rental:, location_space_id:)
      shows = shows_for(contract, rental)
      space_id = location_space_id.presence

      rental.update!(location_space_id: space_id)

      # The show carries its own copy of where it is, and that copy is what the
      # calendar, the overlap checks and everyone's call sheet read.
      shows.each { |show| show.update!(location_id: rental.location_id, location_space_id: space_id) }

      { label: rental.starts_at.strftime("%b %-d"), space: rental.location_space&.name || "Entire Venue" }
    end

    # What else is already in that room at that time, in plain English.
    #
    # SpaceRental#no_overlapping_rentals only runs on create, so a room change
    # would slide into an occupied space without a word. Same 1-minute
    # back-to-back buffer and the same entire-venue rule: a specific room
    # clashes with itself or with a whole-venue hold; moving TO the whole venue
    # clashes with everything at the location.
    def space_conflicts(rental:, location_space_id:)
      buffer = 1.minute
      space_id = location_space_id.presence

      rentals = SpaceRental
        .joins(:contract)
        .includes(:contract, :location_space)
        .where(location_id: rental.location_id)
        .where.not(id: rental.id)
        .where.not(contracts: { status: "cancelled" })
        .where("space_rentals.starts_at < ? AND space_rentals.ends_at > ?", rental.ends_at - buffer, rental.starts_at + buffer)
      rentals = rentals.where(location_space_id: [ space_id, nil ]) if space_id.present?

      rental_conflicts = rentals.map do |other|
        name = other.contract.production_name.presence || other.contract.contractor_name
        "#{name.presence || "Another booking"} is in #{other.space_name} " \
        "#{other.starts_at.strftime("%-l:%M %p").strip}–#{other.ends_at.strftime("%-l:%M %p").strip}"
      end

      shows = Show
        .includes(:location_space)
        .where(location_id: rental.location_id, canceled: false, space_rental_id: nil)
        .where("date_and_time > ? AND date_and_time < ?", rental.starts_at + buffer, rental.ends_at - buffer)
      shows = shows.where(location_space_id: [ space_id, nil ]) if space_id.present?

      show_conflicts = shows.map do |show|
        "#{show.display_name.presence || "An event"} is in #{show.location_space&.name || "Entire Venue"} " \
        "at #{show.date_and_time.strftime("%-l:%M %p").strip}"
      end

      rental_conflicts + show_conflicts
    end

    # Has money actually moved for this date? A paid payment, a payment
    # committed to a payout run, or real revenue recorded against the show.
    #
    # Public because the Change dates screen has to warn about exactly the same
    # dates this method will refuse to delete — a second copy of the rule in the
    # view is a promise the service doesn't keep.
    def settled_for?(contract:, rental:, shows: nil)
      shows ||= shows_for(contract, rental)
      payments = contract.contract_payments.where(show_id: shows.map(&:id)).to_a
      payments += contract.contract_payments.where(due_date: rental.starts_at.to_date).to_a

      payments.any? { |p| p.status_paid? || p.in_payout_run? } ||
        shows.any? { |s| financials_settled?(s) }
    end

    # Someone holds a ticket for one of these shows, or paid for one (an
    # abandoned checkout or a comp given back doesn't count).
    def tickets_held?(shows)
      TicketListing.where(show_id: shows.map(&:id)).any?(&:worth_keeping?)
    end

    private

    def shows_for(contract, rental)
      return [] unless contract.production

      contract.production.shows.where(space_rental_id: rental.id).to_a
    end

    # A ShowFinancials row on its own proves nothing — one gets created just by
    # opening a show's payout page — and neither does revenue typed on the
    # worksheet. Ticket sales get there before the night happens: CocoScout
    # fills its own line from advance sales, and the theater types in what
    # Ticket Tailor sold. Counting any of it settled tonight's show while its
    # payment was still pending, and locked it against a late booth-tech fee
    # (Tim, 2026-10-16). What settles a date is the night being closed out:
    # the contractor confirmed the numbers (data_confirmed), or the
    # performers were paid off them.
    def financials_settled?(show)
      show.show_financials&.data_confirmed? || show.show_payout&.paid? || false
    end

    # Only pending, uncommitted payments for this date come off. Anything paid
    # or already in a run is left exactly as it is.
    #
    # A payment is this date's if it's linked to one of the date's shows, or
    # falls due on it. The by-date half deliberately does NOT require show_id
    # to be nil. A payment can carry a STALE link — to an older run of the same
    # production (see Contract#linkable_shows) — and gating on nil let exactly
    # those survive the date they were written for, matching neither half:
    # not among this rental's shows, and not null. It went on showing as due
    # after the date was gone. What the by-date half does skip is a payment
    # linked to a show on one of the contract's other live dates, which is that
    # date's money and not this one's.
    #
    # This is the same question #settled_for? asks, and the two must answer it
    # the same way: a payment that check would count as this date's has to be a
    # payment this one is willing to remove.
    def drop_pending_payments!(contract, rental, shows)
      pending_payments_for_date(contract, rental, shows).reject(&:in_payout_run?).each(&:destroy!).size
    end

    # The pending payments that are this date's: linked to one of its shows,
    # or falling due on it (see #drop_pending_payments! for why the by-date
    # half doesn't ask for a nil show_id).
    def pending_payments_for_date(contract, rental, shows)
      other_dates_show_ids = Show.where(
        space_rental_id: contract.space_rentals.where.not(id: rental.id).select(:id)
      ).pluck(:id).to_set

      scope = contract.contract_payments.status_pending.where(show_id: shows.map(&:id))
      # A payment of a plan (ContractPaymentPlan) is never one date's, even
      # when it falls due on it.
      by_date = contract.contract_payments.status_pending
                        .where(due_date: rental.starts_at.to_date)
                        .reject { |p| other_dates_show_ids.include?(p.show_id) || p.plan_part? }

      (scope.to_a + by_date).uniq
    end

    # What moves when the date does. A week's or a month's settlement stays
    # where it is: it's due for its whole stretch, not for this night. And
    # when the contract has another booking the same day, "due that day"
    # can't say whose a payment is, so only the linked ones move.
    def movable_payments(contract, rental, shows)
      day = rental.starts_at.to_date
      shares_the_day = contract.space_rentals.where.not(id: rental.id).any? { |other| other.starts_at.to_date == day }
      show_ids = shows.map(&:id)

      pending_payments_for_date(contract, rental, shows)
        .reject { |payment| contract.period_settlement?(payment) }
        .select { |payment| !shares_the_day || show_ids.include?(payment.show_id) }
    end
  end
end
