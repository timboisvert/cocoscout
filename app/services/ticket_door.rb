# frozen_string_literal: true

# The door on show night: checking people in, and selling or comping at the
# door. Check-in is one atomic update, so two phones scanning the same ticket
# can never both admit it.
class TicketDoor
  # What a scan or a tap at the door comes to. kind is one of:
  #   :admitted   — in you go
  #   :already    — this ticket was used (when and by whom are on it)
  #   :wrong_show — a real ticket, for another show
  #   :not_valid  — refunded, voided, or never paid for
  #   :not_found  — no ticket with that code
  #   :transferred — the code a ticket had before it was transferred to
  #                  someone else (or taken back): nobody is admitted, and
  #                  the transfer says who holds the ticket that works
  Result = Data.define(:kind, :ticket, :message, :transfer) do
    def initialize(kind:, ticket:, message:, transfer: nil) = super
  end

  # The buyer's name and email for a door sale, checked: { buyer_name:,
  # buyer_email: }. Ahead of the door opening it's presale and both are
  # required, as online (Tim, 2026-10-23); on the night they're optional.
  def self.buyer!(listing, name, email, error: TicketCheckout::Error)
    name = name.to_s.squish.presence
    email = email.to_s.strip.downcase.presence
    if listing.door_ahead?
      raise error, "Add their name and a valid email so we can send their tickets." if name.nil? || email.nil?
    end
    raise error, "Check their email address." if email && !email.match?(URI::MailTo::EMAIL_REGEXP)

    { buyer_name: name, buyer_email: email }
  end

  def initialize(listing, user)
    @listing = listing
    @user = user
  end

  # A scanned QR (its /tickets/v/<code> link, or the bare code) or a barcode from
  # another site.
  def check_in(scanned)
    code = scanned.to_s.strip
    code = code.split("/v/").last.to_s.split(/[?#]/).first.to_s if code.include?("/v/")
    return result(:not_found, nil, "No ticket with that code") if code.empty?

    ticket = Ticket.scanned(code, listing: @listing)
    return transferred(code) || result(:not_found, nil, "No ticket with that code") unless ticket

    admit(ticket)
  end

  # The copy of a ticket that stopped working when it was transferred
  # (TicketTransfers.trace). Another organization's says nothing.
  def transferred(code)
    transfer = TicketTransfers.trace(code)
    return nil unless transfer && transfer.organization_id == @listing.organization_id

    Result.new(kind: :transferred, ticket: nil, message: TicketTransfers.scan_words(transfer)[:message], transfer: transfer)
  end

  # The tickets of one party on an order (TicketDoorParty#key): the whole
  # order, what the buyer still holds, or what one person received.
  def party_tickets(order, holder = nil)
    case holder.presence
    when nil then order.tickets
    when TicketDoorParty::BUYER then order.tickets.where(ticket_transfer_id: nil)
    else order.tickets.where(ticket_transfer_id: TicketTransfer.where(token: holder).select(:id))
    end
  end

  # at: when the person walked in, for a check-in a phone made with no
  # connection and sent later (TicketDoorActions); now, otherwise.
  def admit(ticket, at: nil)
    if ticket.ticket_listing_id != @listing.id
      other = ticket.ticket_listing
      # Another theater's ticket says nothing about it — not the show, not the
      # buyer — so the result carries no ticket.
      return result(:wrong_show, nil, "This ticket isn't for this organization") if other.organization_id != @listing.organization_id

      return result(:wrong_show, ticket, "This ticket is for #{other.display_title}, #{other.starts_at&.strftime('%a %b %-d, %-l:%M %p')}")
    end

    changed = Ticket.where(id: ticket.id, status: "valid")
                    .update_all(status: "checked_in", checked_in_at: at || Time.current, checked_in_by_id: @user&.id, updated_at: Time.current)
    ticket.reload
    if changed == 1
      # Its pass in a wallet says it was used.
      WalletPasses.changed!(ticket)
      Webhooks.safely("ticket.checked_in") do
        Webhooks.publish(@listing.organization, "ticket.checked_in") { { ticket: Api::Presenters.ticket(ticket) } }
      end
      return result(:admitted, ticket, "Admitted — #{ticket.type_label}")
    end

    case ticket.status
    when "checked_in"
      who = ticket.checked_in_by&.person&.name || ticket.checked_in_by&.email_address
      result(:already, ticket, "Already checked in at #{ticket.checked_in_at.strftime('%-l:%M %p')}#{" by #{who}" if who}")
    else
      message = { "reserved" => "This ticket was never paid for", "exchanged" => "This ticket moved to another date" }
      result(:not_valid, ticket, message.fetch(ticket.status, "This ticket was refunded"))
    end
  end

  # Everyone on an order at once — a party of four walking in together.
  # holder: one party of an order whose tickets were transferred.
  def check_in_order(order, holder: nil)
    raise ArgumentError, "order is for another show" unless order.ticket_listing_id == @listing.id

    party_tickets(order, holder).where(status: "valid").map { |ticket| admit(ticket) }
  end

  # One person from the party, for a tap on its row: the dearest ticket still
  # out first (VIP before General), so the banner names who just walked in.
  # nil once everyone's in.
  def check_in_next(order, holder: nil)
    raise ArgumentError, "order is for another show" unless order.ticket_listing_id == @listing.id

    ticket = party_tickets(order, holder).where(status: "valid").order(price_cents: :desc, id: :asc).first
    ticket && admit(ticket)
  end

  # Check-ins taken back (Tim, 2026-11-16: the wrong person tapped, a
  # party's count too high, the wrong group): each ticket goes back to valid,
  # so its QR code scans again, and a TicketUncheck keeps who checked it in,
  # when, and who took it back. Anyone working tonight's door can take back
  # any check-in at it, not only their own or a fresh one: a mistake is often
  # found by someone else, later. The tickets taken back; one already out,
  # or for another show, is skipped.
  def uncheck(tickets)
    Array(tickets).select { |ticket| ticket.ticket_listing_id == @listing.id }.filter_map do |ticket|
      Ticket.transaction do
        row = Ticket.where(id: ticket.id, status: "checked_in").lock.first
        next unless row

        TicketUncheck.create!(ticket: row, ticket_listing: @listing, unchecked_by: @user,
                              checked_in_at: row.checked_in_at, checked_in_by_id: row.checked_in_by_id)
        row.update_columns(status: "valid", checked_in_at: nil, checked_in_by_id: nil, updated_at: Time.current)
        WalletPasses.changed!(row)
        row
      end
    end
  end

  # Walk-ups paying cash, or comps — recorded so the count, the show's
  # financials and the books see everyone. No fees: the money never touches
  # CocoScout. They're checked in on the spot.
  # products: { product_id => count } bought along with cash tickets; a comp
  # carries none (a bottle is never comped from here).
  #
  # Ahead of the door opening (TicketListing#door_ahead?) it's presale: only
  # what's on sale online, at its online price, to a named buyer with an
  # email, who isn't checked in, keeps the refund policy they were shown and
  # gets their tickets by email (Tim, 2026-10-23).
  #
  # already_in: comps a phone issued, or cash it took, with no connection,
  # recorded once it came back (TicketDoorActions). The people are in the
  # room, so nothing here turns them away: not the comp limit, not the seats
  # left. at: when the phone issued or sold them.
  #
  # pwyc_total_cents: on a Pay what you can date, what the buyer paid in
  # cash for all its tickets, split evenly with the odd cents on the first
  # (Tim, 2026-12-19: "Enter what they paid in all"). Each share is held to
  # the minimum; a share under it is a comp. pwyc_in_all: that total is all
  # the buyer handed over, so its tax is inside it; false when it is the
  # amount for each ticket times the count, whose tax follows the cash
  # setting (PayWhatYouCanCheckout.cash_tax_mode).
  def sell(quantities, kind:, buyer_name: nil, buyer_email: nil, products: {}, already_in: false, at: nil, pwyc_total_cents: nil, pwyc_in_all: true)
    raise ArgumentError, "kind must be cash or comp" unless %w[cash comp].include?(kind)
    raise TicketCheckout::Error, "This show was canceled." if @listing.status == "canceled" || @listing.show.canceled

    ahead = !already_in && @listing.door_ahead?
    buyer = already_in ? { buyer_name: buyer_name.to_s.squish.presence, buyer_email: nil } : self.class.buyer!(@listing, buyer_name, buyer_email)
    if kind == "comp" && !already_in
      # The comp rules (CompRules) hold at the door too.
      raise TicketCheckout::Error, "Comps are off for this show." unless @listing.effective_comps_enabled
      if (left = @listing.comps_left) && left < quantities.to_h.values.sum(&:to_i)
        raise TicketCheckout::Error, left.zero? ? "This date has no comps left to issue." : "This date has #{left} #{'comp'.pluralize(left)} left to issue."
      end
    end

    # A type marked sold out or hidden for this date isn't sold at the door either.
    tiers = if already_in then @listing.ticket_tiers.active.to_a
    elsif ahead then @listing.door_tiers
    else @listing.ticket_tiers.active.select(&:available?)
    end.index_by(&:id)
    raise TicketCheckout::Error, "Nothing's on sale for this date yet." if ahead && tiers.empty?
    requests = quantities.to_h.filter_map { |tier_id, count|
      tier = tiers[tier_id.to_i]
      count = count.to_i
      [ tier, count ] if tier && count.positive?
    }.to_h
    raise TicketCheckout::Error, "Pick at least one ticket." if requests.empty?

    order = nil
    seats = TicketCheckout.seat_requests(requests)
    # Already in the room: the date is locked the same way, and the seats
    # left are not checked.
    hold = already_in ? ->(&work) { @listing.with_lock(&work) } : ->(&work) { Ticketing::Inventory.reserve!(@listing, seats, &work) }
    hold.call do
      order = TicketOrder.create!(organization: @listing.organization, ticket_listing: @listing, status: "paid", paid_at: (already_in && at) || Time.current,
                                  channel: kind == "cash" ? "door_cash" : "comp", money_path: kind == "cash" ? "cash" : "none",
                                  fee_mode: @listing.effective_fee_mode, **buyer,
                                  refund_policy: (RefundPolicy.for(@listing).to_snapshot if ahead))
      # A 4-pack sold at the door is four tickets, everyone checked in.
      checked_in = ahead ? { status: "valid" } : { status: "checked_in", checked_in_at: at || Time.current, checked_in_by: @user }
      with_parties_seated(requests) do
        requests.each do |tier, count|
          prices = if tier.pay_what_you_can?
            kind == "cash" ? self.class.pwyc_shares(tier, count, pwyc_total_cents, already_in: already_in) : Array.new(count, tier.price_cents)
          else
            # A party at a whole-price table shares the table's one price.
            shares = Ticketing::Tables.whole_table_shares(tier, tier.price_cents)
            shares + Array.new([ count - shares.size, 0 ].max) { tier.seat_prices }.flatten
          end
          prices.each do |cents|
            ticket = order.tickets.create!(ticket_tier: tier.base_tier, bundle_tier: (tier if tier.bundle?), ticket_listing: @listing,
                                           **checked_in, price_cents: cents, discount_cents: kind == "comp" ? cents : 0)
            record_tax(order, ticket, mode: tier.pay_what_you_can? ? PayWhatYouCanCheckout.cash_tax_mode(@listing, in_all: pwyc_in_all) : @listing.cash_tax_mode) if kind == "cash"
          end
        end
      end
      if kind == "cash" && products.present?
        # A hold's items start "reserved"; a cash sale is paid on the spot.
        order.update_columns(status: "pending")
        TicketCheckout.set_items!(order, products, reprice: false)
        order.update_columns(status: "paid")
        order.ticket_order_items.update_all(status: "valid", updated_at: Time.current)
      end
      TicketCheckout.price!(order)
      post_cash_sale!(order, ahead: ahead) if kind == "cash"
    end
    TicketSalesSync.sync!(@listing.show)
    TicketOrderConfirmationJob.perform_later(order.id) if order.buyer_email.present?
    TicketingAfterSaleJob.perform_later(order.id)
    order
  rescue Ticketing::Inventory::SoldOut
    raise TicketCheckout::Error, "That's more than the seats left. Raise the seats on the show if the room has space."
  end

  # A cash total for count Pay what you can tickets, split evenly, the odd
  # cents on the first. Each share at or above the minimum, and $0.00 or
  # $1.00 or more; with no
  # connection (already_in) the people are in, so a missing total is the
  # minimum and nothing is refused.
  def self.pwyc_shares(tier, count, total_cents, already_in: false)
    minimum = tier.price_cents.to_i
    if total_cents.nil?
      return Array.new(count, minimum) if already_in

      raise TicketCheckout::Error, "Enter what they paid in all."
    end
    each, odd = total_cents.divmod(count)
    money = ->(cents) { ActiveSupport::NumberHelper.number_to_currency(cents / 100.0) }
    if each < minimum && !already_in
      raise TicketCheckout::Error, "The minimum is #{money.(minimum)} for each ticket#{", #{money.(minimum * count)} for #{count}" if count > 1}. Issue a comp for less."
    end
    # Any paid amount is at least $1.00, as it is everywhere else.
    if each.between?(1, TicketTier::PWYC_LEAST_PAID_CENTS - 1) && !already_in
      raise TicketCheckout::Error, "Enter $0.00 or at least #{money.(TicketTier::PWYC_LEAST_PAID_CENTS)} for each ticket#{", #{money.(TicketTier::PWYC_LEAST_PAID_CENTS * count)} for #{count}" if count > 1}."
    end
    Array.new(count) { |index| index.zero? ? each + odd : each }
  end

  # The door's four numbers: in the room, sold (here or on other sites, comps
  # out), comped, and the seats still available (nil = no limit). left is
  # each door ticket type's, in its own units (a 4-pack counts once).
  def counts
    inventory = @listing.inventory
    held = Ticket.where(ticket_listing_id: @listing.id, status: Ticket::SOLD_STATUSES).joins(:ticket_order)
    comped = held.where(ticket_orders: { channel: "comp" }).count
    {
      checked_in: held.where(status: "checked_in").count,
      sold: held.count - comped + inventory.outside_sold,
      comped: comped,
      available: inventory.remaining,
      left: @listing.door_tiers.to_h { |tier| [ tier.id, tier.units_for(inventory.remaining(tier: tier)) ] }
    }
  end

  private

  # Sold by ticket type and number (no seats picked on the map) where tables
  # go to one party: the party is seated together at the best table with
  # room, chosen before its tickets are made. The box office may seat any
  # party at any table that holds it.
  def with_parties_seated(requests, &block)
    return yield if Ticketing::SeatPlan.current || !@listing.seated?

    seating = Ticketing::Seating.new(@listing)
    chosen = seating.tables.any? ? seating.tables.seats_for(requests, strict: false) : {}
    return yield if chosen.empty?

    Ticketing::SeatPlan.with(chosen.values.flatten, &block)
  end

  def result(kind, ticket, message)
    Result.new(kind: kind, ticket: ticket, message: message)
  end

  # mode: the box office's say for cash ("included": the tax is inside the
  # price they hand over), nil for the organization's tax setting.
  def record_tax(order, ticket, mode: nil)
    tax = TaxCalculator.for_ticket(@listing, ticket.ticket_tier, ticket.price_cents, mode: mode)
    tax.lines.each do |line|
      TaxLine.create!(organization_id: order.organization_id, taxable: ticket, tax_rate: line.tax_rate, name: line.name,
                      rate_bps: line.rate_bps, jurisdiction: line.jurisdiction, remitter: line.remitter, included: line.included,
                      exempt: line.exempt, exemption_reason: line.exemption_reason, base_cents: line.base_cents,
                      tax_cents: line.tax_cents, sale_date: Date.current, event_date: @listing.starts_at&.to_date)
    end
    ticket.update_columns(tax_cents: tax.tax_cents)
  end

  # Cash in the box: the books only (it never touches the CocoScout balance).
  # The show is happening, so it's income now, not an advance sale. Sold
  # ahead, the show isn't happening yet: the sale waits in advance sales
  # like an online one, and TicketMoneyRelease makes it income the day after.
  def post_cash_sale!(order, ahead: false)
    return unless order.total_cents.positive?

    lines = TicketOrderSettlement.sale_lines(order).map do |line|
      case line[:account]
      when :cocoscout_balance then line.merge(account: :door_cash, amount_cents: order.total_cents)
      when :advance_ticket_sales then ahead ? line : line.merge(account: :ticket_income)
      when :advance_product_sales then ahead ? line : line.merge(account: :product_income)
      else line
      end
    end
    LedgerPosting.post!(organization: order.organization, source: order, kind: "sale",
                        entry_date: Date.current, cash_date: Date.current,
                        memo: "Door sale #{order.code}", lines: lines)
  end
end
