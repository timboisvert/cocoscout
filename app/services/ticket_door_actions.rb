# frozen_string_literal: true

# What a phone did while working the door with no connection, applied once
# its connection is back. The page (door_controller.js) works from a saved
# copy of the guest list, keeps each action in a list to send, and sends
# the list here.
#
# Each action carries the phone's own id and the phone's time. An action is
# applied once however many times it is sent (TicketDoorAction's id is
# unique for a date), and a batch is applied in order by the phone's time.
#
# Nothing is refused: the person was already let in. What does not add up
# (a ticket checked in twice, a refunded ticket, a code that is no ticket,
# comps past the limit or the seats left) is applied as far as it can be
# and kept with a note for the date's list in Ticketing
# (Manage::TicketDoorActionsController).
#
# An action is a hash: "id", "kind" (check_in, undo, deliver, comp), "at"
# (the phone's time, ISO 8601), and for
#   check_in: "ticket_id", or "code" (what was scanned or typed)
#   undo:     "ticket_id"
#   deliver:  "item_id"
#   comp:     "quantities" ({ ticket type id => how many }), "buyer_name"
class TicketDoorActions
  # The most actions one request applies; the phone sends the rest next.
  MAX_PER_BATCH = 200
  # A check-in made with a connection whose answer never reached the phone
  # is made again from the saved copy and sent later. The same person
  # checking the same ticket in within this long is that one check-in, not
  # a ticket used twice.
  SAME_TAP = 2.minutes

  def initialize(listing, user, level:, device_id: nil, device_name: nil)
    @listing = listing
    @user = user
    @level = level
    @device_id = device_id.to_s.first(100).presence
    @device_name = device_name.to_s.first(100).presence
    @door = TicketDoor.new(listing, user)
  end

  # The TicketDoorAction of each action, in the order they were applied. An
  # action with no id or an unknown kind is left out: it can't be recorded.
  def apply(actions)
    received = Time.current
    rows = Array(actions).first(MAX_PER_BATCH).each_with_index.filter_map do |raw, index|
      row = raw.respond_to?(:to_unsafe_h) ? raw.to_unsafe_h : raw
      next unless row.is_a?(Hash)

      row = row.with_indifferent_access
      id = row[:id].to_s.strip
      next if id.empty? || id.length > 100 || !TicketDoorAction::KINDS.include?(row[:kind].to_s)

      [ phone_time(row[:at], received), index, id, row ]
    end
    rows.sort_by { |at, index, _id, _row| [ at, index ] }.map { |at, _index, id, row| apply_one(id, row, at, received) }
  end

  private

  # The phone's clock, never later than now: a phone running fast would
  # otherwise check people in ahead of time.
  def phone_time(value, received)
    at = begin
      Time.zone.iso8601(value.to_s)
    rescue ArgumentError
      nil
    end
    [ at || received, received ].min
  end

  def apply_one(id, row, at, received)
    existing = @listing.door_actions.find_by(client_id: id)
    return existing if existing

    action = @listing.door_actions.new(organization_id: @listing.organization_id, user: @user, client_id: id, kind: row[:kind].to_s,
                                       device_id: @device_id, device_name: @device_name, acted_at: at, received_at: received,
                                       outcome: "error")
    TicketDoorAction.transaction(requires_new: true) do
      # The id is claimed first, so the same action sent twice at once is
      # applied by one of them.
      action.save!
      send("apply_#{action.kind}", action, row)
      action.save!
    end
    action
  rescue StandardError => e
    # Sent twice at once: the other request has it.
    existing = @listing.door_actions.find_by(client_id: id)
    return existing if existing

    # One action that can't be applied never holds up the rest, or stays
    # on the phone forever: it is kept for someone to look at.
    Rails.logger.error("[working the door, no connection] #{e.class}: #{e.message}")
    Sentry.capture_exception(e) if defined?(Sentry) && !e.is_a?(ActiveRecord::RecordNotUnique)
    @listing.door_actions.create!(organization_id: @listing.organization_id, user: @user, client_id: id, kind: row[:kind].to_s,
                                  device_id: @device_id, device_name: @device_name, acted_at: at, received_at: received,
                                  outcome: "error", needs_look: true, code: row[:code].to_s.first(200).presence,
                                  note: "#{who_did(at)} #{ACTION_WORDS.fetch(row[:kind].to_s)} with no connection, and CocoScout could not record it.")
  end

  ACTION_WORDS = { "check_in" => "checked a ticket in", "undo" => "unchecked a ticket", "deliver" => "marked a product delivered",
                   "comp" => "issued comps" }.freeze

  def apply_check_in(action, row)
    ticket = find_ticket(row)
    action.code = scanned_code(row[:code]).first(200).presence
    unless ticket
      what = action.code ? "A code that is not a ticket (#{action.code.truncate(40)})" : "A ticket CocoScout does not have"
      return flag(action, "unknown", "#{what} was let in #{by_words(action)}.")
    end

    result = @door.admit(ticket, at: action.acted_at)
    # Another organization's ticket says nothing about itself here.
    return flag(action, "wrong_date", "A ticket for another organization was let in #{by_words(action)}.") if result.ticket.nil?

    action.ticket = ticket
    action.ticket_order_id = ticket.ticket_order_id
    case result.kind
    when :admitted
      action.outcome = "checked_in"
    when :already
      return action.outcome = "already" if same_tap?(ticket.checked_in_by_id, ticket.checked_in_at, action)

      first = [ "at #{clock(ticket.checked_in_at)}", (name = name_of(ticket.checked_in_by)) && "by #{name}" ].compact.join(" ")
      flag(action, "already", "#{whose(ticket)} was checked in twice: #{first}, and #{by_words(action)}.")
    when :wrong_show
      other = ticket.ticket_listing
      flag(action, "wrong_date", "#{whose(ticket)}, for #{other.display_title} on #{other.starts_at&.strftime('%A, %B %-d at %-l:%M %p')}, was let in #{by_words(action)}.")
    else
      state = { "reserved" => "was never paid for", "exchanged" => "had moved to another date" }.fetch(ticket.status, "had been refunded")
      flag(action, "not_valid", "#{whose(ticket)} #{state}, and was let in #{by_words(action)}.")
    end
  end

  def apply_undo(action, row)
    ticket = @listing.tickets.find_by(id: row[:ticket_id])
    return action.outcome = "unknown" unless ticket

    action.ticket = ticket
    action.ticket_order_id = ticket.ticket_order_id
    action.outcome = @door.uncheck([ ticket ]).any? ? "unchecked" : "nothing_to_undo"
  end

  def apply_deliver(action, row)
    item = @listing.ticket_order_items.find_by(id: row[:item_id])
    return flag(action, "unknown", "A product CocoScout does not have on this date was handed over #{by_words(action)}.") unless item

    action.ticket_order_item = item
    action.ticket_order_id = item.ticket_order_id
    buyer = item.ticket_order&.buyer_name.presence || item.ticket_order&.code
    what = [ item.label, buyer && "for #{buyer}" ].compact.join(" ")
    return flag(action, "not_valid", "#{what} was handed over #{by_words(action)}, and its order had been refunded.") unless item.sold?

    if item.fulfilled?
      return action.outcome = "already" if same_tap?(item.fulfilled_by_id, item.fulfilled_at, action)

      first = [ item.fulfilled_at && "at #{clock(item.fulfilled_at)}", (name = name_of(item.fulfilled_by)) && "by #{name}" ].compact.join(" ")
      return flag(action, "already", "#{what} was marked delivered twice: #{first.presence || 'once before'}, and #{by_words(action)}.")
    end

    item.update!(fulfilled_quantity: item.quantity, fulfilled_at: action.acted_at, fulfilled_by: @user)
    action.outcome = "delivered"
  end

  def apply_comp(action, row)
    quantities = row[:quantities].respond_to?(:to_unsafe_h) ? row[:quantities].to_unsafe_h : row[:quantities]
    quantities = quantities.is_a?(Hash) ? quantities.to_h { |tier_id, count| [ tier_id.to_s, count.to_i.clamp(0, 50) ] }.select { |_, count| count.positive? } : {}
    name = row[:buyer_name].to_s.squish.first(120).presence
    count = quantities.values.sum
    action.details = { "quantities" => quantities, "buyer_name" => name }
    comps = "#{count} #{'comp'.pluralize(count)}#{" for #{name}" if name}"
    unless TicketingDoorAccess.at_least?(@level, :box_office)
      return flag(action, "not_allowed", "#{who_did(action.acted_at)} issued #{comps} with no connection, and only box office issues comps. They are not recorded.")
    end

    order, outcome, note = issue_comps(quantities, name, action, comps)
    action.ticket_order = order
    action.details = action.details.merge("tickets" => order.tickets.size) if order
    note ? flag(action, outcome, note) : action.outcome = outcome
  end

  # The comps as a comp order, everyone checked in at the phone's time.
  # Past the comp limit or the seats left they are recorded all the same,
  # with a note. Each try is its own savepoint, so one that fails leaves
  # nothing behind.
  def issue_comps(quantities, name, action, comps)
    count = quantities.values.sum
    left = @listing.comps_left
    over = if !@listing.effective_comps_enabled then "and comps are off for this date."
    elsif left && left < count then "and this date had #{left} left to issue."
    end
    # The phone's clock said the date was open for working the door; ours
    # may not yet. The people are in either way.
    early = @listing.door_ahead?
    unless over || early
      begin
        return [ comp_order(quantities, name, action), "comped", nil ]
      rescue TicketCheckout::Error
        over = "more than the seats that were left."
        capacity = true
      end
    end
    order = comp_order(quantities, name, action, already_in: true)
    return [ order, "comped", nil ] unless over

    [ order, capacity ? "over_capacity" : "over_comp_limit", "#{who_did(action.acted_at)} issued #{comps} with no connection, #{over}" ]
  rescue TicketCheckout::Error, Ticketing::Inventory::SoldOut => e
    [ nil, "error", "#{who_did(action.acted_at)} issued #{comps} with no connection, and they could not be recorded: #{e.message}" ]
  end

  def comp_order(quantities, name, action, already_in: false)
    TicketOrder.transaction(requires_new: true) do
      @door.sell(quantities, kind: "comp", buyer_name: name, at: action.acted_at, already_in: already_in)
    end
  end

  # By id (a tap on the saved list), else by what was scanned or typed, read
  # the way TicketDoor#check_in reads it.
  def find_ticket(row)
    return @listing.tickets.find_by(id: row[:ticket_id]) if row[:ticket_id].present?

    code = scanned_code(row[:code])
    return nil if code.empty?

    Ticket.find_by(code: code) || Ticket.find_by(ticket_listing_id: @listing.id, external_barcode: code)
  end

  def scanned_code(value)
    code = value.to_s.strip
    code = code.split("/v/").last.to_s.split(/[?#]/).first.to_s if code.include?("/v/")
    code
  end

  def same_tap?(by_id, at, action)
    by_id.present? && by_id == @user&.id && at.present? && (at - action.acted_at).abs <= SAME_TAP
  end

  def flag(action, outcome, note)
    action.outcome = outcome
    action.needs_look = true
    action.note = note
  end

  # "Dana Scully's ticket (General, order K7QX2M)".
  def whose(ticket)
    order = ticket.ticket_order
    name = ticket.holder_name.presence || order.buyer_name.presence
    "#{name ? "#{name}'s ticket" : 'A ticket'} (#{ticket.type_label}, order #{order.code})"
  end

  # "at 7:50 PM by Sam Lee with no connection".
  def by_words(action)
    [ "at #{clock(action.acted_at)}", (name = name_of(@user)) && "by #{name}", "with no connection" ].compact.join(" ")
  end

  def who_did(at)
    "At #{clock(at)}, #{name_of(@user) || 'someone'}"
  end

  def name_of(user)
    user && (user.person&.name.presence || user.email_address)
  end

  def clock(time)
    time.in_time_zone(@listing.organization.time_zone.presence || TimeZones.default).strftime("%-l:%M %p")
  end
end
