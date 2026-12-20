# frozen_string_literal: true

module Ticketing
  # Group sales (advanced ticketing plan §3): a block of seats held for a
  # group (a count on a date sold by count, real seats on a date sold by
  # seat), invoiced the moment it's booked, turned into tickets when the
  # invoice is paid (or early, for a trusted group), given back when it
  # isn't paid in time.
  #
  # The invoice is the money: it posts to the books as ticket income owed
  # (Invoice#post_to_books) and its payments land in the balance the way any
  # invoice's do (InvoiceCollection, Invoice#receive!). The ticket order is
  # the seats: channel "group", money_path "external", so settlement never
  # counts the money twice. Paid through our pay page, the block costs the
  # organization 50¢ a paid seat (fee!), like every sale through our
  # checkout (D4).
  class GroupSales
    class Error < StandardError; end

    FEE_CENTS = TicketPricing::PLATFORM_FEE_CENTS

    # Hold the seats, write the invoice, and (unless the box office is
    # waiting to) email it to the leader.
    def self.book!(listing, attrs, by: nil, send_invoice: true)
      show = listing.show
      raise Error, "This show was canceled." if listing.status == "canceled" || show.canceled
      raise Error, "This show has already happened." if show.date_and_time < Time.current

      booking = listing.group_bookings.new(attrs)
      raise Error, "Enter the group's price for each seat." if booking.price_cents.nil? && booking.ticket_tier&.pay_what_you_can?

      booking.organization = listing.organization
      booking.created_by = by
      booking.status = "booked"
      raise Error, booking.errors.full_messages.to_sentence unless booking.valid?
      raise Error, "Pick one of this date's ticket types." if booking.ticket_tier.ticket_listing_id != listing.id || booking.ticket_tier.bundle?
      pwyc_price!(booking)

      seats = listing.seated? ? pick_seats(listing, booking.ticket_tier, booking.seats) : nil
      raise Inventory::SoldOut if listing.seated? && seats.nil?

      Inventory.reserve!(listing, { booking.ticket_tier => booking.seats }, seats: (seats && { booking.ticket_tier => seats.map(&:id) })) do
        booking.save!
        if seats
          hold_seats!(booking, seats.map(&:id))
        else
          booking.create_quantity_hold!(organization: listing.organization, ticket_listing: listing, ticket_tier: booking.ticket_tier, quantity: booking.seats)
        end
        booking.update!(invoice: build_invoice(booking))
      end
      send_invoice!(booking, by: by) if send_invoice
      booking
    rescue Inventory::SoldOut
      raise Error, short_words(listing, attrs[:ticket_tier] || attrs["ticket_tier"])
    end

    def self.short_words(listing, tier)
      left = listing.inventory.remaining(tier: tier)
      left ? "Only #{left} #{'seat'.pluralize(left)} of that type #{left == 1 ? 'is' : 'are'} left, so the block doesn't fit." : "The block doesn't fit in the seats left."
    end

    # The seats for a block on a chart: together in one row when a row has
    # room; otherwise whole rows of the type's zone, the best row first.
    # Wheelchair spaces and companion seats are left for people who need
    # them while the other seats can hold the group.
    def self.pick_seats(listing, tier, count, seating: nil, except: [])
      seating ||= Seating.new(listing)
      free = seating.free_seats(tier).reject { |seat| except.include?(seat.id) }
      if listing.access_seats_kept?
        plain = free.reject(&:accessible?)
        free = plain if plain.size >= count
      end
      return nil if count <= 0 || free.size < count

      rows = free.group_by { |seat| [ seat.seat_section_id, seat.row_label ] }.values.sort_by { |row| row.map(&:best_rank).min }
      rows.each do |row|
        run = BestAvailable.contiguous_run(row.sort_by(&:number), count)
        return run if run
      end
      rows.flat_map { |row| row.sort_by(&:number) }.first(count)
    end

    # The block's seats on the chart, held under the group's name until
    # they become tickets or are let go.
    def self.hold_seats!(booking, seat_ids)
      listing = booking.ticket_listing
      hold = booking.seat_hold || booking.create_seat_hold!(organization: listing.organization, ticket_listing: listing, name: booking.name, kind: "group", created_by: booking.created_by)
      hold.update!(released_at: nil, name: booking.name)
      seat_ids.each { |id| hold.hold_seats.create!(ticket_listing: listing, seat_id: id) }
      hold
    end

    # The box office moves the block to other seats: exactly as many as the
    # block has, each free (or the group's own) and sold as its ticket type.
    def self.move_seats!(booking, seat_ids)
      raise Error, "This group's seats are no longer held." unless booking.booked? && booking.seat_hold
      ids = Array(seat_ids).map(&:to_i).reject(&:zero?).uniq
      raise Error, "Pick #{booking.seats} #{'seat'.pluralize(booking.seats)}; #{ids.size} #{ids.size == 1 ? 'is' : 'are'} picked." unless ids.size == booking.seats

      listing = booking.ticket_listing
      listing.with_lock do
        hold = booking.seat_hold
        mine = hold.hold_seats.pluck(:seat_id)
        seating = Seating.new(listing)
        tier = booking.ticket_tier.base_tier
        ids.each do |id|
          seat = seating.seats[id]
          raise Error, "One of those seats is not on this date's chart." unless seat
          raise Error, "#{seat.label} is not sold as #{booking.ticket_tier.name}." unless tier.sells_seat?(seat)
          raise Error, "#{seat.label} is already sold or held." if seating.taken?(id) && mine.exclude?(id)
        end
        hold.hold_seats.where.not(seat_id: ids).delete_all
        (ids - mine).each { |id| hold.hold_seats.create!(ticket_listing: listing, seat_id: id) }
      end
      WaitlistOfferJob.perform_later(listing.id) if listing.waitlist_entries.live.exists?
      booking
    end

    # The date's seat map for moving a block: the group's own seats read as
    # free, so they start picked.
    def self.seats_payload(booking)
      mine = booking.seat_hold ? booking.seat_hold.hold_seats.pluck(:seat_id).to_set : Set.new
      payload = Seating.new(booking.ticket_listing).payload
      payload[:sections].each { |section| section[:seats].each { |seat| seat[:status] = "free" if seat[:status] == "held" && mine.include?(seat[:id]) } }
      payload
    end

    # The invoice goes to the leader: with the "seats held" email the first
    # time, as a reminder after that. Marked sent on the invoice, so its own
    # reminders go by themselves before and after the due date.
    def self.send_invoice!(booking, by: nil)
      invoice = booking.invoice
      raise Error, "This invoice is #{invoice ? invoice.status : 'gone'}." unless invoice&.open?

      if invoice.sent_count.zero?
        TicketGroupMailer.booked(booking).deliver_later
        invoice.update!(sent_at: Time.current, sent_count: 1)
        :invoice
      else
        InvoiceDelivery.send_invoice!(invoice, sender: by) ? :reminder : nil
      end
    end

    # The block changes while it is still held: its dates any time, its
    # seats and price until money comes in. New numbers make a new invoice
    # (an invoice is never rewritten) and the old one is cancelled; a leader
    # who had the old one is emailed the new numbers.
    # Pay what you can: the group's price for each seat is entered, and held
    # to the minimum and to $0.00 or $1.00 and up, as a buyer's amount is.
    def self.pwyc_price!(booking)
      tier = booking.ticket_tier
      return unless tier&.pay_what_you_can?

      price = booking.price_cents.to_i
      raise Error, "The minimum is #{ActiveSupport::NumberHelper.number_to_currency(tier.price_cents / 100.0)} for each seat." if price < tier.price_cents
      raise Error, "Enter $0.00 or a price of at least $1.00 for each seat." if price.between?(1, TicketTier::PWYC_LEAST_PAID_CENTS - 1)
    end
    private_class_method :pwyc_price!

    def self.change!(booking, attrs, by: nil)
      raise Error, "This booking is #{booking.status_label.downcase}." unless booking.booked?

      listing = booking.ticket_listing
      was = booking.attributes.slice("seat_count", "comp_count", "price_cents", "due_on", "release_on")
      old_seats = booking.seats
      booking.assign_attributes(attrs.slice(:seat_count, :comp_count, :price_cents, :due_on, :release_on, :notes).compact)
      numbers = %w[seat_count comp_count price_cents].any? { |key| booking[key] != was[key] }
      dates = %w[due_on release_on].any? { |key| booking[key] != was[key] }
      raise Error, "Money has come in on this invoice, so its seats and price stay as they are. Refund single tickets from the order once the tickets are issued." if numbers && !booking.invoice&.paid_cents.to_i.zero?
      raise Error, booking.errors.full_messages.to_sentence unless booking.valid?
      pwyc_price!(booking)

      sent = booking.invoice_sent?
      listing.with_lock do
        resize!(booking, old_seats)
        booking.save!
        if numbers
          old = booking.invoice
          booking.update!(invoice: build_invoice(booking))
          Invoice.find(old.id).void!("Replaced by #{booking.invoice.display_number}: the group changed") if old
          booking.invoice.update!(sent_at: Time.current, sent_count: 1) if sent
        elsif dates && booking.invoice&.open?
          booking.invoice.update!(due_on: booking.due_on, memo: held_until_words(booking))
        end
        booking.update!(warned_at: nil) if booking.release_on > Date.current + TicketGroupBooking::WARNING_DAYS
      end
      TicketGroupMailer.changed(booking).deliver_later if sent && (numbers || dates)
      WaitlistOfferJob.perform_later(listing.id) if booking.seats < old_seats && listing.waitlist_entries.live.exists?
      booking
    rescue Inventory::SoldOut
      raise Error, short_words(listing, booking.ticket_tier)
    end

    # More seats join the block (the best free ones of its type); fewer
    # give up the last of them.
    def self.resize!(booking, old_seats)
      listing = booking.ticket_listing
      delta = booking.seats - old_seats
      return if delta.zero?

      if (hold = booking.seat_hold)
        if delta.positive?
          more = pick_seats(listing, booking.ticket_tier, delta)
          raise Inventory::SoldOut unless more

          more.each { |seat| hold.hold_seats.create!(ticket_listing: listing, seat_id: seat.id) }
        else
          hold.hold_seats.where(seat_id: booking.held_seats.last(-delta).map(&:id)).delete_all
        end
      elsif booking.quantity_hold
        raise Inventory::SoldOut if delta.positive? && !Inventory.new(listing).fits?({ booking.ticket_tier => delta })

        booking.quantity_hold.update!(quantity: booking.seats)
      end
    end

    def self.held_until_words(booking) = "The seats are held for you until #{booking.release_on.strftime('%B %-d, %Y')}."

    # The invoice: the paid seats a line, the chaperones a no-charge line.
    # Round numbers: the organization absorbs the fees on a group.
    def self.build_invoice(booking)
      listing = booking.ticket_listing
      show = listing.show
      night = "#{listing.display_title}, #{show.date_and_time.strftime('%A, %B %-d, %Y at %-l:%M %p')}"
      invoice = booking.organization.invoices.new(
        bill_to_name: booking.name, bill_to_email: booking.contact_email, bill_to_attention: booking.contact_name,
        issued_on: Date.current, due_on: booking.due_on, category_key: "tickets", production: listing.production, show: show,
        created_by: booking.created_by, pay_by_card: true, pay_by_bank: true, pay_by_check: true, reminders: "before_and_overdue",
        memo: held_until_words(booking)
      )
      invoice.invoice_lines.build(description: "#{booking.seat_count} #{'seat'.pluralize(booking.seat_count)}, #{night}", quantity: booking.seat_count, unit_cents: booking.price_cents)
      invoice.invoice_lines.build(description: "#{booking.comp_count} chaperone #{'seat'.pluralize(booking.comp_count)}, no charge", quantity: booking.comp_count, unit_cents: 0) if booking.comp_count.positive?
      invoice.save!
      invoice
    end

    # The invoice was paid in full: the block becomes tickets, and a block
    # paid through our pay page costs the organization its 50¢ a seat.
    def self.invoice_paid!(booking, payment)
      return unless booking

      ticket!(booking) if booking.booked?
      # Our 50¢ per paid seat, once, when any payment on the invoice came
      # through our pay page, whichever payment finished it (Tim,
      # 2026-12-10). An invoice paid entirely by check or cash carries none.
      fee!(booking) if payment&.via == "online" || booking.invoice&.invoice_payments&.where(via: "online")&.exists?
    end

    # The block as one ticket order on the group's name, the leader's names
    # on the tickets in order, chaperones' seats free. The hold gives way to
    # the tickets in the same breath, so the seats are never counted twice
    # nor sold from under the group; on a chart, each ticket takes one of
    # the seats that were held.
    def self.ticket!(booking, by: nil)
      return booking.ticket_order if booking.ticketed?
      raise Error, "This booking is #{booking.status_label.downcase}." unless booking.booked?

      listing = booking.ticket_listing
      tier = booking.ticket_tier
      names = booking.names_list
      seats = booking.held_seats
      order = nil
      ActiveRecord::Base.transaction do
        booking.quantity_hold&.release!
        booking.seat_hold&.release!
        Inventory.reserve!(listing, { tier => booking.seats }, seats: (seats.any? ? { tier => seats.map(&:id) } : nil)) do
          order = TicketOrder.create!(organization: listing.organization, ticket_listing: listing, status: "paid", paid_at: Time.current,
                                      channel: "group", money_path: "external", fee_mode: "org",
                                      buyer_name: booking.name, buyer_email: booking.contact_email, buyer_phone: booking.contact_phone,
                                      issued_by: by || booking.created_by, note: "Group booking: #{booking.contact_name}",
                                      refund_policy: RefundPolicy.for(listing).to_snapshot)
          booking.seats.times do |i|
            comp = i >= booking.seat_count
            order.tickets.create!(ticket_tier: tier, ticket_listing: listing, status: "valid", holder_name: names[i], seat: seats[i], seat_section: seats[i]&.seat_section,
                                  price_cents: booking.price_cents, discount_cents: (comp ? booking.price_cents : 0))
          end
          TicketCheckout.price!(order)
          booking.update!(status: "ticketed", ticket_order: order, ticketed_at: Time.current)
        end
      end
      TicketSalesSync.sync!(listing.show)
      TicketGroupMailer.tickets_ready(booking).deliver_later
      order
    rescue Inventory::SoldOut
      raise Error, "The seats held for this group were sold from under it; check the date's seats before issuing."
    end

    # CocoScout's 50¢ a paid seat, out of the organization's balance, once.
    def self.fee!(booking)
      cents = FEE_CENTS * booking.seat_count
      return if cents.zero? || OrgCashEntry.exists?(source_type: "TicketGroupBooking", source_id: booking.id, entry_type: "ticket_sale")

      now = Time.current
      OrgCashEntry.post!(organization: booking.organization, entry_type: "ticket_sale", amount_cents: -cents, source: booking,
                         description: "CocoScout's fee on group tickets, #{booking.name}", occurred_at: now)
      LedgerPosting.post!(organization: booking.organization, source: booking, kind: "group_fee", entry_date: now.to_date, cash_date: now.to_date,
                          memo: "CocoScout's fee on group tickets, #{booking.name}",
                          lines: [ { account: :cocoscout_balance, amount_cents: -cents }, { account: :ticketing_fees, amount_cents: cents } ])
    end

    # The names the leader pasted, applied to the tickets once there are any.
    def self.name!(booking, names)
      booking.update!(names: names.to_s)
      return unless booking.ticketed? && booking.ticket_order

      list = booking.names_list
      booking.ticket_order.tickets.order(:id).each_with_index { |ticket, i| ticket.update_columns(holder_name: list[i], updated_at: Time.current) }
    end

    # Seats back on sale, invoice cancelled, leader told. canceled: the box
    # office called it off rather than the clock running out.
    def self.release!(booking, canceled: false, by: nil)
      return booking unless booking&.booked?

      booking.transaction do
        booking.update!(status: (canceled ? "canceled" : "released"), released_at: Time.current)
        booking.quantity_hold&.release!
        booking.seat_hold&.release!
        booking.invoice.void!(canceled ? "Group booking canceled" : "Seats released: not paid by #{booking.release_on.strftime('%b %-d')}") if booking.invoice&.open?
      end
      TicketGroupMailer.released(booking).deliver_later unless canceled && by
      WaitlistOfferJob.perform_later(booking.ticket_listing_id) if booking.ticket_listing.waitlist_entries.live.exists?
      booking
    end

    # The daily pass (GroupHoldReleaseJob): warn the leader a few days out,
    # release what wasn't paid in time.
    def self.sweep!(today = Date.current)
      # A group that has paid part of its invoice keeps its seats: letting
      # them go would cancel an invoice with the group's money on it.
      TicketGroupBooking.booked.where(release_on: ...today).includes(:invoice, :quantity_hold, ticket_listing: :show).find_each { |b| release!(b) unless b.part_paid? }
      TicketGroupBooking.booked.where(warned_at: nil).where(release_on: ..(today + TicketGroupBooking::WARNING_DAYS)).includes(:invoice, ticket_listing: :show).find_each do |booking|
        next if booking.part_paid?

        booking.update!(warned_at: Time.current)
        TicketGroupMailer.release_warning(booking).deliver_later
      end
    end
  end
end
