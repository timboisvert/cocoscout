# frozen_string_literal: true

require "csv"

# Giving tickets away: a manager names the people (or pastes a guest list),
# picks a ticket type, and each person gets a real order — free, no card, no
# fees — with the normal email and QR codes. Comps take seats like any other
# ticket, so a full show says so. All of them are given, or none.
class TicketComps
  class Error < StandardError; end

  Guest = Data.define(:name, :email, :tier, :quantity)
  # A pasted line that can't be given as it is, or a repeat left out.
  Problem = Data.define(:line, :text, :reason)
  Paste = Data.define(:guests, :problems, :repeats)

  # What a pasted list would give, said before anything's given: who gets
  # what, the total against the date's comps, the seats and the giver's
  # allowance left, and whatever stops it. ready? when it can all be given.
  Preview = Data.define(:paste, :total, :comps_left, :allowance_left, :seats, :email_them, :blockers) do
    def guests = paste.guests
    def ready? = guests.any? && paste.problems.empty? && blockers.empty?

    # The one thing to fix, for the alert when it isn't ready.
    def stopper
      blockers.first || paste.problems.first&.then { |p| "Line #{p.line}: #{p.reason}" } || "Paste at least one person, one per line."
    end
  end

  # A pasted guest list, one person per line: "Name, email", "Name <email>",
  # columns copied from a spreadsheet (tabs) or a CSV, or just an email (who
  # then goes on the guest list by it), with an optional count ("Name,
  # email, 2") and a ticket type's name to override the one picked. A first
  # line of column names (no email, no count, a "Name" or "Email") is
  # skipped. A repeated email is left out and said so; a line it can't read
  # is kept as a problem, never dropped. email_them: every line needs an email.
  def self.parse(text, listing:, default_tier:, email_them: false)
    tiers = listing.ticket_tiers.active.reject(&:bundle?)
    guests = []
    problems = []
    repeats = []
    seen = {}
    text.to_s.lines.each.with_index(1) do |raw, number|
      line = raw.strip
      next if line.empty?

      parts = split_columns(line)
      next if parts.empty? # a spreadsheet's empty row: ",,,"
      next if guests.empty? && problems.empty? && repeats.empty? && header?(parts)

      problem = ->(reason) { problems << Problem.new(line: number, text: line.first(120), reason: reason) }
      emails = parts.flat_map { |p| p.scan(FollowerIntake::EMAIL) }
      next problem.call("More than one email on this line.") if emails.size > 1
      if (bad = parts.find { |p| p.include?("@") && !p.match?(FollowerIntake::EMAIL) })
        next problem.call("#{bad} isn't an email address.")
      end

      email = emails.first&.downcase
      at = email ? parts.index { |p| p.match?(FollowerIntake::EMAIL) } : parts.size
      count = tier = nil
      before = []
      after = []
      parts.each_with_index do |part, i|
        if i == at
          # "Rosa Delgado <rosa@example.com>": the name shares the column.
          rest = part.sub(/<?#{Regexp.escape(part[FollowerIntake::EMAIL])}>?/, "").delete('"<>').squish
          before << rest if rest.present?
        elsif count.nil? && part.match?(/\A\d+\z/)
          count = part.to_i
        elsif tier.nil? && (match = tiers.find { |t| part.casecmp?(t.name) })
          tier = match
        else
          (i < at ? before : after) << part.delete('"').squish
        end
      end
      # Spreadsheet columns "First, Last, Email": the name is what comes before
      # the email ("email, Name" has it after; other columns after it are ignored).
      name = (before.presence || after).join(" ").squish.presence || email

      if name.nil?
        problem.call("No name or email on this line.")
      elsif count && !count.between?(1, 99)
        problem.call("#{count} isn't a number of tickets to issue.")
      elsif email_them && email.nil?
        problem.call("No email to send #{name} their tickets.")
      elsif email && seen[email]
        repeats << Problem.new(line: number, text: line.first(120), reason: "Same email as line #{seen[email]}, so left out.")
      else
        seen[email] = number if email
        guests << Guest.new(name: name.first(120), email: email, tier: tier || default_tier, quantity: count || 1)
      end
    end
    Paste.new(guests: guests, problems: problems, repeats: repeats)
  end

  # A line's columns: tabs from a spreadsheet, else commas or semicolons, with
  # a CSV's quotes ("Delgado, Rosa",rosa@example.com) honored.
  def self.split_columns(line)
    sep = [ "\t", ",", ";" ].find { |s| line.include?(s) }
    columns = if sep.nil? then [ line ]
    else
      begin
        CSV.parse_line(line, col_sep: sep).to_a
      rescue CSV::MalformedCSVError
        line.split(sep)
      end
    end
    columns.map { |c| c.to_s.strip }.reject(&:empty?)
  end

  # A CSV's header row: no email, no count, and a column called Name or Email.
  def self.header?(parts)
    parts.none? { |p| p.include?("@") || p.match?(/\A\d+\z/) } && parts.any? { |p| p.match?(/\b(?:name|e-?mail)\b/i) }
  end

  # A pasted list checked before it's given (Preview). tier: the one picked
  # for the batch; allowance_left: the most this giver may give (nil, no limit).
  def self.preview(listing, text, tier:, email_them:, allowance_left: nil)
    paste = parse(text, listing: listing, default_tier: tier, email_them: email_them)
    guests = paste.guests.select(&:tier)
    total = paste.guests.sum(&:quantity)
    inventory = Ticketing::Inventory.new(listing)
    requests = TicketCheckout.seat_requests(guests.group_by(&:tier).transform_values { |gs| gs.sum(&:quantity) })
    seats = requests.map { |t, asked| { tier: t, asked: asked, left: inventory.remaining(tier: t) } }
    comps_left = listing.comps_left

    blockers = []
    blockers << "Pick a ticket type." if guests.size < paste.guests.size
    blockers << "This show was canceled." if listing.status == "canceled" || listing.show.canceled
    blockers << "Comps are off for this show." unless listing.effective_comps_enabled
    if comps_left && total > comps_left
      blockers << "This date has #{comps_left.zero? ? 'no' : comps_left} #{'comp'.pluralize(comps_left)} left to issue, and this list is #{total}."
    end
    if allowance_left && total > allowance_left
      blockers << "You can issue #{allowance_left.zero? ? 'no' : allowance_left} more #{'comp'.pluralize(allowance_left)} for this date, and this list is #{total}."
    end
    short = seats.select { |s| s[:left] && s[:asked] > s[:left] }
    short.each { |s| blockers << "#{s[:tier].name} has #{s[:left]} #{'seat'.pluralize(s[:left])} left, and this list needs #{s[:asked]}." }
    if short.empty? && (overall = inventory.remaining) && (needed = requests.values.sum) > overall
      blockers << "The show has #{overall} #{'seat'.pluralize(overall)} left, and this list needs #{needed}."
    end

    Preview.new(paste: paste, total: total, comps_left: comps_left, allowance_left: allowance_left, seats: seats,
                email_them: email_them, blockers: blockers)
  end

  def self.give!(listing, guests, by:, note: nil, email_them: true)
    raise Error, "Add at least one person." if guests.empty?
    raise Error, "This show was canceled." if listing.status == "canceled" || listing.show.canceled
    # The comp rules (CompRules): off, nobody gives any; a date with a limit
    # gives no more than it has left, whoever is giving.
    raise Error, "Comps are off for this show." unless listing.effective_comps_enabled
    if (left = listing.comps_left) && left < guests.sum { |g| g.quantity.to_i }
      raise Error, left.zero? ? "This date has no comps left to issue." : "This date has #{left} #{'comp'.pluralize(left)} left to issue."
    end

    bad = guests.find { |g| g.name.blank? || g.quantity.to_i < 1 || g.tier.nil? || (g.email.present? && !g.email.match?(URI::MailTo::EMAIL_REGEXP)) }
    raise Error, "Check #{bad.name.presence || 'each row'}: every person needs a name, a ticket type and a count, and a valid email if there is one." if bad

    requests = TicketCheckout.seat_requests(guests.group_by(&:tier).transform_values { |gs| gs.sum(&:quantity) })
    orders = []
    Ticketing::Inventory.reserve!(listing, requests) do
      guests.each do |guest|
        order = TicketOrder.create!(organization: listing.organization, ticket_listing: listing, status: "paid", paid_at: Time.current,
                                    channel: "comp", money_path: "none", fee_mode: listing.effective_fee_mode,
                                    buyer_name: guest.name.squish, buyer_email: guest.email.presence,
                                    issued_by: by, note: note.to_s.squish.presence)
        # A 4-pack given is four tickets, one per person.
        guest.quantity.times do
          guest.tier.seat_prices.each do |cents|
            order.tickets.create!(ticket_tier: guest.tier.base_tier, bundle_tier: (guest.tier if guest.tier.bundle?), ticket_listing: listing,
                                  status: "valid", price_cents: cents, discount_cents: cents)
          end
        end
        TicketCheckout.price!(order)
        orders << order
      end
    end

    orders.each { |order| TicketOrderConfirmationJob.perform_later(order.id) if email_them && order.buyer_email.present? }
    TicketingAfterSaleJob.perform_later(orders.last.id, together: orders.map(&:id))
    orders
  rescue Ticketing::Inventory::SoldOut
    raise Error, sold_out_message(listing, requests)
  end

  # ---- Changing a comp after it's issued (Tim, 2026-11-17) --------------
  # The side that issued a comp can change it, or remove it, until the show
  # starts: the people on a contract from the date's ticket sales page on
  # My, and the people who run a connected organization or a production
  # team manager from their sales page (GivesComps). Any of them, for any
  # comp their side issued: it doesn't matter who on it did
  # (TicketSalesAccess.comp_side). The organization's own managers do the
  # same from the guest list and the order's page, at any time.

  # The comps on a date this person's side issued: order ids.
  def self.side_ids(listing, user)
    user ? TicketSalesAccess.comp_ids_of(listing, TicketSalesAccess.comp_side(user, listing)) : []
  end

  # ...and the ones they may still change: all of them until the show starts.
  def self.changeable_ids(listing, user)
    listing.show.date_and_time > Time.current ? side_ids(listing, user) : []
  end

  # Whether this comp is one of them, and still holds tickets.
  def self.changeable_by?(order, user)
    return false unless order&.channel == "comp"

    changeable_ids(order.ticket_listing, user).include?(order.id) && order.tickets.any? { |ticket| Ticket::SOLD_STATUSES.include?(ticket.status) }
  end

  # ---- Change this comp (Tim, 2026-12-30) --------------------------------
  # One window, one move: the name, the email, and how many tickets of each
  # type the comp has ("1 General Admission becomes 2 VIP"). A ticket that
  # changes type keeps its code, so a comp that was handed over still
  # scans. A type that is full can be given more seats by a manager, for
  # this comp alone: its count goes up and the new seats are the guest's in
  # the same breath, so they are never on sale. The same for a room that is
  # full, when the ticket types have no counts of their own: the date holds
  # more people than its room (TicketListing#extra_places). The comp
  # remembers what was added for it (TicketOrder#comp_added_seats), and
  # those seats go away again when the comp gives them up.

  # A ticket type as the window shows it. left: seats nobody has (nil: no
  # count of its own). taken: by anyone, this comp's included.
  TierRow = Data.define(:tier, :quantity, :taken, :left)

  # What every comp's window on a date needs, read once: its ticket types,
  # and the room when it is the room that limits the date.
  Window = Data.define(:listing, :rows, :seated, :room_name, :room_holds, :room_left, :comps_left) do
    def row(tier_id) = rows.find { |row| row.tier.id == tier_id }
  end

  def self.window(listing)
    tiers = listing.ticket_tiers.active.reject(&:bundle?).sort_by { |t| [ t.position, t.id ] }
    inventory = listing.inventory
    seated = listing.seated?
    rows = tiers.map do |tier|
      taken = inventory.taken(tier: tier)
      left = seated ? inventory.remaining(tier: tier) : (tier.quantity && [ tier.quantity - taken, 0 ].max)
      TierRow.new(tier: tier, quantity: (tier.quantity unless seated), taken: taken, left: left)
    end
    by_room = room_limits?(listing, tiers)
    Window.new(listing: listing, rows: rows, seated: seated,
               room_name: (listing.show.location_space&.name.presence || "The room" if by_room),
               room_holds: (inventory.capacity if by_room), room_left: (inventory.remaining if by_room),
               comps_left: (listing.comps_left if listing.effective_comps_enabled))
  end

  # The room is what stops this date: sold by count, and not every ticket
  # type has a count of its own (Ticketing::Inventory#capacity).
  def self.room_limits?(listing, tiers)
    !listing.seated? && !(tiers.any? && tiers.all?(&:quantity)) && listing.show.location_space&.capacity.to_i.positive?
  end

  # What a change did, for the notice.
  Changed = Data.define(:order, :moved, :holds, :added, :room_added, :freed, :taken_back, :emailed)

  # counts: { ticket type id => how many }, for the types on the window; a
  # type left out keeps what it has. email_them: send every ticket again
  # when the tickets changed. add_seats: a manager's word that a full type
  # (or room) gets the seats this needs. manager: one of the organization's
  # own, who answers to no side's allowance and no start time.
  def self.change!(order, by:, name:, email:, counts: nil, email_them: false, add_seats: false, manager: false, allowance_left: nil)
    listing = order.ticket_listing
    raise Error, "Only a comp can be changed here." unless order.channel == "comp"
    raise Error, "This show was canceled." if listing.status == "canceled" || listing.show.canceled
    raise Error, "This comp can't be changed any more." unless manager || changeable_by?(order, by)

    result = nil
    address_changed = false
    TicketOrder.transaction do
      listing.lock!
      held = order.tickets.where(status: Ticket::SOLD_STATUSES).order(:id).to_a
      raise Error, "This comp was canceled, so issue a new one instead." if held.empty?

      address_changed = set_guest!(order, name: name, email: email)
      result = set_tickets!(order, listing, held, counts.to_h, by: by, add_seats: add_seats, manager: manager, allowance_left: allowance_left)
    end

    moved = result[:moved]
    TicketSalesSync.sync!(listing.show) if moved
    emailed = order.buyer_email.present? && (address_changed || (moved && email_them))
    TicketOrderConfirmationJob.perform_later(order.id) if emailed
    Changed.new(order: order, moved: moved, holds: result[:holds], added: result[:added], room_added: result[:room_added], freed: result[:freed],
                taken_back: result[:taken_back], emailed: emailed)
  rescue Ticketing::Inventory::SoldOut
    raise Error, "Those seats were taken while you were choosing. Nothing was changed."
  rescue ActiveRecord::RecordInvalid => e
    raise Error, e.record.errors.full_messages.to_sentence
  rescue TicketOrderRefund::Error => e
    raise Error, e.message
  end

  # The guest's name and email. A comp that has an email had its tickets
  # sent there, so the email stays required, and a changed address gets the
  # tickets. A comp without one may gain one, which gets them too. Returns
  # whether the tickets go to a new address.
  def self.set_guest!(order, name:, email:)
    name = name.to_s.squish
    email = email.to_s.strip.downcase.presence
    had = order.buyer_email.presence
    raise Error, "Add the guest's name." if name.blank?
    raise Error, "Add their email. Their tickets were sent to #{had}, so this comp needs an address." if had && email.blank?
    raise Error, "\"#{email}\" isn't an email address. Nothing was changed." if email && !email.match?(URI::MailTo::EMAIL_REGEXP)

    order.update!(buyer_name: name, buyer_email: email)
    email.present? && email != had&.downcase
  end

  # The tickets brought to the counts asked for, under the date's lock.
  def self.set_tickets!(order, listing, held, counts, by:, add_seats:, manager:, allowance_left:)
    tiers = listing.ticket_tiers.active.reject(&:bundle?).index_by(&:id)
    current = held.group_by(&:ticket_tier_id)
    targets = tiers.to_h { |id, _| [ id, (counts.key?(id.to_s) ? counts[id.to_s] : (counts[id] || current[id]&.size)).to_i ] }
    raise Error, "A ticket count can't be less than 0." if targets.values.any?(&:negative?)

    other = held.count { |ticket| !tiers.key?(ticket.ticket_tier_id) }
    total = targets.values.sum + other
    raise Error, "A comp needs at least one ticket. To take them all back, remove this comp." if total.zero?
    raise Error, "A comp holds up to 20 tickets." if total > 20

    gains = targets.select { |id, n| n > current[id].to_a.size }.to_h { |id, n| [ tiers[id], n - current[id].to_a.size ] }
    losses = targets.select { |id, n| n < current[id].to_a.size }.to_h { |id, n| [ tiers[id], current[id].size - n ] }
    nothing = { moved: false, holds: holds_words(held), added: {}, room_added: 0, freed: {}, taken_back: {} }
    return nothing if gains.empty? && losses.empty?

    losses.each do |tier, _|
      inside = current[tier.id].count(&:checked_in?)
      next if targets[tier.id] >= inside

      raise Error, "#{inside} of the #{tier.name} #{'ticket'.pluralize(inside)} #{inside == 1 ? 'is' : 'are'} checked in, so #{tier.name} can't go below #{inside}."
    end

    net = gains.values.sum - losses.values.sum
    if net.positive?
      raise Error, "Comps are off for this show." unless listing.effective_comps_enabled
      if (left = listing.comps_left) && left < net
        raise Error, left.zero? ? "This date has no comps left to issue, and this adds #{net}." : "This date has #{left} #{'comp'.pluralize(left)} left to issue, and this adds #{net}."
      end
      if !manager && allowance_left && net > allowance_left
        raise Error, allowance_left.zero? ? "You have no comps left to issue for this date." : "You can issue #{allowance_left} more #{'comp'.pluralize(allowance_left)} for this date."
      end
    end

    added, room_added = make_room!(order, listing, tiers.values, held, targets, gains, add_seats: add_seats, manager: manager)

    # A ticket leaving one type becomes one a fuller type needs, and keeps
    # its code; on a date sold by the seat it can't, since its seat is the
    # old type's. Tickets not checked in go first.
    leaving = losses.flat_map { |tier, n| current[tier.id].sort_by { |t| t.checked_in? ? 1 : 0 }.first(n) }
    wanted = gains.flat_map { |tier, n| [ tier ] * n }
    requests = targets.select { |_, n| n.positive? }.transform_keys { |id| tiers[id] }
    Ticketing::Inventory.reserve!(listing, requests, held.map(&:id)) do
      unless listing.seated?
        while leaving.any? && wanted.any?
          ticket = leaving.shift
          tier = wanted.shift
          ticket.update!(ticket_tier: tier, bundle_tier: nil, price_cents: tier.price_cents, discount_cents: tier.price_cents,
                         benefit_value_cents: BenefitTickets.value_for(tier))
        end
      end
      wanted.each do |tier|
        order.tickets.create!(ticket_tier: tier, ticket_listing: listing, status: "valid", price_cents: tier.price_cents, discount_cents: tier.price_cents)
      end
    end
    if leaving.any?
      TicketOrderRefund.issue!(order, ticket_ids: leaving.map(&:id), by: by, reason: "Comp changed", notify: false, outside_policy: true)
    end

    taken_back = take_back!(order, listing, losses, room: [ -net, 0 ].max)
    freed = losses.to_h { |tier, n| [ tier, n - taken_back[tier].to_i ] }.select { |_, n| n.positive? }
    TicketCheckout.price!(order.reload)
    { moved: true, holds: holds_words(order.tickets.where(status: Ticket::SOLD_STATUSES).includes(:ticket_tier).to_a),
      added: added, room_added: room_added, freed: freed, taken_back: taken_back }
  end

  # Seats for what the comp is growing into. A type with a count of its own
  # that is short gets the difference, and so does the room, when a manager
  # said so; anyone else, or a manager who didn't, hears what is short.
  def self.make_room!(order, listing, tiers, held, targets, gains, add_seats:, manager:)
    inventory = Ticketing::Inventory.new(listing, excluding: held.map(&:id))
    if listing.seated?
      gains.each_key do |tier|
        free = inventory.remaining(tier: tier).to_i
        next if targets[tier.id] <= free

        raise Error, "#{tier.name} has #{free.zero? ? 'no seats' : "only #{free} #{'seat'.pluralize(free)}"} free. On a date sold by the seat, seats can't be added here."
      end
      return [ {}, 0 ]
    end

    short = gains.keys.select(&:quantity).to_h { |tier| [ tier, targets[tier.id] - [ tier.quantity - inventory.taken(tier: tier), 0 ].max ] }.select { |_, n| n.positive? }
    room_short = 0
    if room_limits?(listing, tiers) && (left = inventory.remaining)
      room_short = [ targets.values.sum - left, 0 ].max
    end
    return [ {}, 0 ] if short.empty? && room_short.zero?

    unless manager && add_seats
      tier, need = short.first
      words = if tier
        own = [ tier.quantity - inventory.taken(tier: tier), 0 ].max - held.count { |t| t.ticket_tier_id == tier.id }
        own = [ own, 0 ].max
        "#{tier.name} has #{own.zero? ? 'no seats' : "only #{own} #{'seat'.pluralize(own)}"} left."
      else
        "The room is full."
      end
      words += " Switch on adding #{'seat'.pluralize(need || room_short)} for this comp to go past that." if manager
      raise Error, words
    end

    short.each { |tier, n| tier.update!(quantity: tier.quantity + n) }
    listing.update!(extra_places: listing.extra_places + room_short) if room_short.positive?
    record = order.comp_added_seats.dup
    short.each { |tier, n| record[tier.id.to_s] = record[tier.id.to_s].to_i + n }
    record["room"] = record["room"].to_i + room_short if room_short.positive?
    order.update!(comp_added_seats: record)
    [ short, room_short ]
  end

  # Seats that were added for this comp, taken away again as it gives them
  # up: never more than were added, and never a seat someone else has.
  # given_up: { tier => seats it let go }; room: places the comp shrank by.
  def self.take_back!(order, listing, given_up, room: 0)
    record = order.reload.comp_added_seats.dup
    return {} if record.empty?

    inventory = Ticketing::Inventory.new(listing)
    back = {}
    given_up.each do |tier, n|
      tier.reload
      next unless tier.quantity

      n = [ n, record[tier.id.to_s].to_i, tier.quantity - inventory.taken(tier: tier), tier.quantity - 1 ].min
      next unless n.positive?

      tier.update!(quantity: tier.quantity - n)
      record[tier.id.to_s] -= n
      back[tier] = n
    end
    places = [ room, record["room"].to_i, listing.extra_places ].min
    if places.positive?
      listing.update!(extra_places: listing.extra_places - places)
      record["room"] -= places
    end
    order.update!(comp_added_seats: record.select { |_, n| n.to_i.positive? })
    back
  end

  # "2 × VIP", "1 × General Admission, 2 × VIP".
  def self.holds_words(tickets)
    tickets.group_by(&:type_label).map { |label, ts| "#{ts.size} × #{label}" }.join(", ")
  end

  # What the change did, as the notice says it.
  def self.changed_words(changed)
    order = changed.order
    name = order.buyer_name.presence || "This guest"
    count = order.tickets.count { |t| Ticket::SOLD_STATUSES.include?(t.status) }
    return "Saved. The comp is for #{name} now.#{" Their tickets are on the way to #{order.buyer_email}." if changed.emailed}" unless changed.moved

    parts = [ "#{name}'s comp is now #{changed.holds}." ]
    seats = changed.added.map { |tier, n| "#{tier.name} went from #{tier.quantity - n} #{'seat'.pluralize(tier.quantity - n)} to #{tier.quantity}" }
    seats << "this date holds #{changed.room_added} more #{changed.room_added == 1 ? 'person' : 'people'} than its room" if changed.room_added.positive?
    seats += changed.taken_back.map { |tier, n| "#{tier.name} is back to #{tier.quantity} #{'seat'.pluralize(tier.quantity)}" }
    seats += changed.freed.map { |tier, n| "#{n} #{tier.name} #{n == 1 ? 'seat is' : 'seats are'} back on sale" }
    parts << "#{seats.to_sentence(two_words_connector: ', and ').upcase_first}." if seats.any?
    parts << "#{order.buyer_email} was emailed #{count == 1 ? 'the ticket' : (count == 2 ? 'both tickets' : "all #{count} tickets")}." if changed.emailed
    parts.join(" ")
  end

  # The comp taken back: its tickets stop working, its seats are free and
  # it no longer counts against the giver's number. The guest is emailed if
  # the comp has their address. Not once any of them has checked in.
  # Seats that were added for it go away with it, unless a manager keeps
  # them (keep_added), and then they are on sale. Returns the refund and
  # the seats taken away, by ticket type.
  def self.remove!(order, by:, manager: false, keep_added: false)
    raise Error, "Only a comp can be removed here." unless order.channel == "comp"
    raise Error, "This comp can't be removed any more." unless manager ? order.tickets.any? { |t| Ticket::SOLD_STATUSES.include?(t.status) } : changeable_by?(order, by)
    if order.tickets.any?(&:checked_in?)
      raise Error, "#{order.buyer_name.presence || 'This guest'} has already checked in, so this comp can't be removed."
    end

    listing = order.ticket_listing
    given_up = order.tickets.select { |t| Ticket::SOLD_STATUSES.include?(t.status) }.group_by(&:ticket_tier).transform_values(&:size)
    refund = TicketOrderRefund.issue!(order, by: by, reason: "Comp removed from the guest list", notify: true, outside_policy: manager)
    back = keep_added ? {} : listing.with_lock { take_back!(order, listing, given_up, room: given_up.values.sum) }
    TicketSalesSync.sync!(listing.show) if back.any?
    [ refund, back ]
  rescue TicketOrderRefund::Error => e
    raise Error, e.message
  end

  # Which type ran short, and where its seats went: "Front Row VIP has no
  # seats left: 3 sold here, 9 on Ticket Tailor."
  def self.sold_out_message(listing, requests)
    inventory = Ticketing::Inventory.new(listing)
    tier, = (requests || {}).find { |t, seats| (left = inventory.remaining(tier: t)) && left < seats }
    return "That's more than the seats left. Raise the seats on the show if the room has space." unless tier

    left = inventory.remaining(tier: tier)
    return "#{tier.name} has only #{left} #{left == 1 ? 'seat' : 'seats'} left." if left.positive?

    where = [ ("#{inventory.sold(tier: tier)} sold here" if inventory.sold(tier: tier).positive?), inventory.outside_words(tier: tier).presence ].compact
    "#{tier.name} has no seats left#{": #{where.to_sentence}" if where.any?}. Raise its seats if the room has space."
  end
end
