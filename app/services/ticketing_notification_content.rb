# frozen_string_literal: true

# The variables each Ticketing notice fills its template with, worked out from
# the records it's about. Numbers come from Ticketing::ListingStats, so an
# email never disagrees with the show's page. Anything a buyer typed is
# escaped before it lands in an email.
class TicketingNotificationContent
  def self.routes
    Rails.application.routes.url_helpers
  end

  def self.url_options
    Rails.application.config.action_mailer.default_url_options || { host: "localhost", port: 3000 }
  end

  def self.money(cents)
    ActiveSupport::NumberHelper.number_to_currency(cents.to_i / 100.0)
  end

  def self.h(text)
    ERB::Util.html_escape(text.to_s)
  end

  def self.show_vars(listing)
    show = listing.show
    {
      show_title: h(listing.display_title),
      show_date: show.date_and_time.strftime("%A, %B %-d"),
      show_time: show.date_and_time.strftime("%-l:%M %p"),
      show_url: routes.manage_ticket_listing_url(listing, **url_options)
    }
  end

  # Every ticket sold, here or on another site, of the seats to sell once
  # comps are set aside: the show page's Sold tile (Tim, 2026-10-10: never
  # CocoScout's count alone).
  def self.sold_line(stats)
    stats.sold_words
  end

  # "12 of 50", or "12" with no seat limit, the same way.
  def self.sold_count(stats)
    stats.seats_to_sell ? "#{stats.sold_anywhere} of #{stats.seats_to_sell}" : stats.sold_anywhere.to_s
  end

  # "3 Champagne bottles and 2 Programs", or "" when none.
  def self.products_line(stats)
    stats.by_product.map { |row| "#{row.sold} #{h(row.name)}" }.to_sentence
  end

  # A small table for an email: header cells, then rows of cells. All inline
  # styles, no newlines (ContentTemplate turns newlines into <br>).
  def self.table(head, rows, right_from: 1)
    cell = lambda do |text, index, header: false, strong: false|
      align = index >= right_from ? "right" : "left"
      style = "padding:6px 10px;border-bottom:1px solid #e5e7eb;text-align:#{align};font-size:14px;#{'white-space:nowrap;' if index >= right_from}" \
              "#{'color:#6b7280;font-size:12px;text-transform:uppercase;letter-spacing:0.03em;' if header}#{'font-weight:600;' if strong}"
      %(<#{header ? 'th' : 'td'} style="#{style}">#{text}</#{header ? 'th' : 'td'}>)
    end
    body = rows.map do |row|
      strong = row.is_a?(Hash)
      cells = strong ? row[:cells] : row
      "<tr>#{cells.each_with_index.map { |text, i| cell.call(text, i, strong: strong) }.join}</tr>"
    end.join
    %(<table role="presentation" cellpadding="0" cellspacing="0" style="width:100%;border-collapse:collapse;margin:8px 0"><tr>#{head.each_with_index.map { |text, i| cell.call(text, i, header: true) }.join}</tr>#{body}</table>)
  end

  # Sales by ticket type, then products, then the money: what the show-day
  # and show-summary notices show the theater.
  def self.sales_table(stats, checked_in: false)
    head = [ "Ticket", "Sold", "Sales" ]
    head.insert(2, "In") if checked_in
    # Each type's tickets sold here or on other sites (and their money, as
    # typed), comps on their own row: the show page's numbers.
    rows = stats.by_tier.reject { |r| r.tier.archived_at && r.sold.zero? && r.outside.zero? }.map do |row|
      sold = row.seats_to_sell ? "#{row.sold_anywhere} of #{row.seats_to_sell}" : row.sold_anywhere.to_s
      cells = [ h(row.tier.name), sold, money(row.gross_cents + stats.outside_cents(tier: row.tier)) ]
      cells.insert(2, stats.held_tickets.count { |t| t.ticket_tier_id == row.tier.id && t.checked_in? }.to_s) if checked_in
      cells
    end
    rows << [ "Comps", stats.comps.to_s, *(checked_in ? [ stats.held_tickets.count { |t| t.order_channel == "comp" && t.checked_in? }.to_s ] : []), "—" ] if stats.comps.positive?
    stats.by_product.each do |row|
      cells = [ "#{h(row.name)} (product)", row.sold.to_s, money(row.gross_cents) ]
      cells.insert(2, "#{row.handed_over} delivered") if checked_in
      rows << cells
    end
    total = [ "Total", (stats.sold_anywhere + stats.comps + stats.products_sold).to_s, money(stats.sales_anywhere_cents + stats.product_cents) ]
    total.insert(2, stats.checked_in.to_s) if checked_in
    rows << { cells: total }
    elsewhere = stats.outside_sold.positive? ? %(<p style="font-size:13px;color:#6b7280;margin:8px 0 0">Includes #{h(stats.outside_words)}.</p>) : ""
    table(head, rows) + elsewhere
  end

  def self.sale(order)
    listing = order.ticket_listing
    stats = Ticketing::ListingStats.of(listing)
    held = order.tickets.select { |t| Ticket::SOLD_STATUSES.include?(t.status) }
    items = order.ticket_order_items.select(&:sold?)
    show_vars(listing).merge(
      buyer_name: h(order.buyer_name.presence || "Someone"),
      ticket_count: ActionController::Base.helpers.pluralize(held.size, "ticket"),
      ticket_summary: h(held.group_by(&:ticket_tier).map { |tier, ts| "#{ts.size} #{tier.name}" }.join(", ")),
      products: items.map { |i| "#{i.quantity} #{h(i.name)}" }.to_sentence,
      order_total: money(order.total_cents),
      org_net: money(order.org_net_cents - order.tax_cents),
      sold_line: sold_line(stats),
      products_sold: products_line(stats),
      order_url: routes.manage_ticket_order_url(order.id, **url_options)
    )
  end

  # How a door sale was paid, for the door-sale email. "A tapped card or
  # phone" covers Tap to Pay on iPhone and on Android alike.
  DOOR_PAYMENTS = { "door_tap" => "a tapped card or phone", "door_card" => "scan to pay", "door_cash" => "cash" }.freeze

  def self.door_sale(order)
    sale(order).merge(
      seller_name: h(person_name(order.issued_by) || "Someone at the door"),
      payment_method: DOOR_PAYMENTS.fetch(order.channel, "the door"),
      buyer_name: h(order.buyer_name.to_s.squish)
    )
  end

  # One email for comps given together (a guest list is one order per guest).
  def self.comps(orders, by:)
    listing = orders.first.ticket_listing
    stats = Ticketing::ListingStats.of(listing)
    count = orders.sum { |o| o.tickets.size }
    people = orders.map { |o| "#{o.buyer_name.presence || 'Someone'} (#{o.tickets.size})" }
    show_vars(listing).merge(
      giver_name: h(person_name(by) || "Someone"),
      ticket_count: ActionController::Base.helpers.pluralize(count, "comp"),
      recipients: h(people.to_sentence),
      sold_line: sold_line(stats)
    )
  end

  def self.pass_redeemed(order)
    listing = order.ticket_listing
    stats = Ticketing::ListingStats.of(listing)
    holding = order.tickets.first&.ticket_pass_holding
    left = holding && !holding.season? ? holding.credits_left : nil
    show_vars(listing).merge(
      holder_name: h(order.buyer_name.presence || "Someone"),
      pass_name: h(holding&.ticket_pass&.name || "a pass"),
      ticket_count: ActionController::Base.helpers.pluralize(order.tickets.size, "ticket"),
      where_used: order.channel == "door_pass" ? "at the door" : "online",
      credits_left: left ? "#{left} #{left == 1 ? 'credit' : 'credits'} left on the pass" : "",
      sold_line: sold_line(stats),
      order_url: routes.manage_ticket_order_url(order.id, **url_options)
    )
  end

  def self.person_name(user)
    return nil unless user

    user.person&.name.presence || user.email_address
  end

  def self.show_day(listing)
    stats = Ticketing::ListingStats.of(listing)
    show_vars(listing).merge(sold_line: sold_line(stats), comps: stats.comps.positive? ? stats.comps : "",
                             products_sold: products_line(stats), sales_table: sales_table(stats),
                             door_list_url: routes.manage_ticket_listing_door_list_url(listing, **url_options))
  end

  def self.after_show(listing)
    stats = Ticketing::ListingStats.of(listing)
    show_vars(listing).merge(sold: stats.sold, checked_in: stats.checked_in, no_shows: stats.no_shows.to_i.positive? ? stats.no_shows : "",
                             comps: stats.comps.positive? ? stats.comps : "", sales_table: sales_table(stats, checked_in: true),
                             org_net: money(stats.net_cents))
  end

  def self.milestone(listing, what: nil)
    stats = Ticketing::ListingStats.of(listing)
    tiers = listing.ticket_tiers.active.map { |t| [ h(t.name), tier_price_words(t), t.quantity ? t.quantity.to_s : "No limit" ] }
    show_vars(listing).merge(what: h(what || "Every ticket"), remaining: stats.remaining.to_i, sold_line: sold_line(stats),
                             tiers_table: table([ "Ticket", "Price", "Seats" ], tiers),
                             public_url: routes.short_link_url(code: ShortLink.canonical_for!(listing.production).code, date: ShortLink.date_suffix(listing.show), **url_options))
  end

  def self.refund(refund, problem: nil)
    order = refund.ticket_order
    what = [ (ActionController::Base.helpers.pluralize(refund.ticket_ids.size, "ticket") if refund.ticket_ids.any?),
             (refund.items.map(&:label).map { |l| h(l) }.to_sentence if refund.item_ids.any?) ].compact.join(" and ")
    money_note = case order.money_path
    when "cash" then "It was a cash sale at the door, so the money is handed back from the cash box."
    when "none" then "These were comps, so no money moves."
    else order.ticket_listing.released_at ? "It comes out of your available balance." : "It comes out of what this show has sold."
    end
    show_vars(order.ticket_listing).merge(
      buyer_name: h(order.buyer_name.presence || "the buyer"),
      amount: money(refund.amount_cents),
      ticket_count: ActionController::Base.helpers.pluralize(refund.ticket_ids.size, "ticket"),
      what: what.presence || "the price difference",
      fees_kept: refund.keep_fees ? "yes" : "",
      refunded_by: h(refund.refunded_by&.person&.name || refund.refunded_by&.email_address || "Someone"),
      reason: h(refund.reason),
      problem: h(problem),
      order_code: order.code,
      money_note: money_note,
      order_url: routes.manage_ticket_order_url(order.id, **url_options)
    )
  end

  # A disputed charge (TicketDispute): a ticket order, or a pass, a
  # membership, a donation, or a course registration bought without one.
  # `stage` is :inquiry (the bank's, before any dispute, with no money
  # taken), :opened, or :won.
  def self.dispute(record, stage:, amount_cents:, respond: true)
    evidence = record.is_a?(TicketOrder) ? "; the check-in times on the order are good evidence" : ""
    headline, explanation = case stage
    when :inquiry
      [ "Bank inquiry", "The buyer's bank sent an inquiry about this charge. It isn't a dispute yet, and no money has left your balance. Respond in Stripe#{evidence}. If it becomes a dispute, the amount and Stripe's $15 fee come out of your balance." ]
    when :opened
      [ "Disputed charge", "The buyer requested their money back from their bank. The amount and Stripe's $15 fee came out of your balance.#{" Respond in Stripe#{evidence}." if respond}" ]
    when :won
      [ "Dispute won", "The bank sided with you. The amount is back in your balance. Stripe keeps its $15 fee." ]
    end
    { headline: headline, explanation: explanation, amount: money(amount_cents) }.merge(disputed_vars(record))
  end

  # What was disputed, who bought it, and the page that shows it.
  def self.disputed_vars(record)
    case record
    when TicketOrder
      vars = show_vars(record.ticket_listing)
      url = routes.manage_ticket_order_url(record.id, **url_options)
      vars.merge(disputed_line: "Order #{record.code} for <strong>#{vars[:show_title]}</strong> on #{vars[:show_date]}",
                 buyer_name: h(record.buyer_name.presence || "A buyer"), view_text: "View the order", record_url: url,
                 order_code: record.code, order_url: url)
    when TicketPassHolding
      url = routes.manage_ticket_pass_url(record.ticket_pass_id, **url_options)
      { disputed_line: "<strong>#{h(record.ticket_pass.name)}</strong>, bought on #{record.paid_at&.strftime('%B %-d, %Y')}",
        buyer_name: h(record.holder_name.presence || "A buyer"), view_text: "View the pass", record_url: url, show_url: url }
    when TicketMembership
      url = routes.manage_ticket_membership_url(record.token, **url_options)
      { disputed_line: "A <strong>#{h(record.level.name)}</strong> membership, bought on #{record.paid_at&.strftime('%B %-d, %Y')}",
        buyer_name: h(record.holder_name.presence || "A buyer"), view_text: "View the membership", record_url: url, show_url: url }
    when TicketDonation
      url = routes.manage_ticket_donations_url(**url_options)
      { disputed_line: "A donation given on #{record.paid_at&.strftime('%B %-d, %Y')}",
        buyer_name: h(record.donor_name.presence || "A donor"), view_text: "View donations", record_url: url, show_url: url }
    when CourseRegistration
      offering = record.course_offering
      url = routes.manage_course_offering_url(offering.id, **url_options)
      { disputed_line: "A seat in <strong>#{h(offering.title)}</strong>, paid on #{(record.paid_at || record.registered_at)&.strftime('%B %-d, %Y')}",
        buyer_name: h(record.person&.name.presence || "A student"), view_text: "View the course", record_url: url, show_url: url }
    when Invoice
      url = routes.manage_money_invoice_url(record.id, **url_options)
      { disputed_line: "Invoice #{h(record.display_number)} to <strong>#{h(record.bill_to_name)}</strong>",
        buyer_name: h(record.bill_to_name.presence || "A customer"), view_text: "View the invoice", record_url: url, show_url: url }
    when ContractPayment
      contract = record.contract
      url = routes.manage_contract_url(contract.id, **url_options)
      { disputed_line: "A payment on the contract for <strong>#{h(contract.display_name)}</strong>, paid on #{record.paid_date&.strftime('%B %-d, %Y')}",
        buyer_name: h(contract.contractor_name.presence || "A contractor"), view_text: "View the contract", record_url: url, show_url: url }
    end
  end

  def self.withdrawal(withdrawal)
    sent = withdrawal.status == "sent"
    {
      headline: sent ? "#{money(withdrawal.amount_cents)} is on its way to your bank" : "A withdrawal to your bank didn't go through",
      explanation: if sent
                     "#{withdrawal.automatic ? 'Your automatic withdrawal' : 'Your withdrawal'} of #{money(withdrawal.amount_cents)} left your CocoScout balance. It usually reaches your bank within two business days."
                   else
                     "We couldn't send #{money(withdrawal.amount_cents)}: #{h(withdrawal.error)}. The money is still in your CocoScout balance."
                   end,
      balance_url: routes.manage_ticket_balance_url(**url_options)
    }
  end

  # Money past the 12-month rule, with no bank connected to send it to.
  def self.held_a_year(cents)
    {
      headline: "Connect your bank: #{money(cents)} has been in your balance for over a year",
      explanation: "CocoScout sends money that's been in your balance for more than a year back to your bank. " \
                   "Connect your organization's bank so we can send you #{money(cents)}.",
      balance_url: routes.manage_ticket_balance_url(**url_options)
    }
  end

  def self.cancellation_done(listing, refunded_count:, refunded_cents:, failed_count:)
    show_vars(listing).merge(refunded_count: refunded_count, refunded_amount: money(refunded_cents),
                             failed_count: failed_count.positive? ? failed_count : "",
                             orders_url: routes.manage_ticket_orders_url(listing_id: listing.id, **url_options))
  end

  # Yesterday's sales, by show: what sold, and where each of those shows
  # stands now. Only shows that sold (or were refunded) that day are listed;
  # the digest isn't a status report on every show (Tim, 2026-10-06). A day
  # with no sales and no refunds sends nothing (`anything`).
  def self.daily_summary(organization, day)
    # Moved tickets aren't new sales: count each purchase once, as bought.
    orders = organization.ticket_orders.was_paid.where(exchanged_from_id: nil).where.not(channel: "comp")
                         .where(paid_at: day.all_day).includes(:tickets, ticket_listing: :show)
    refunds = TicketRefund.succeeded.where(organization_id: organization.id, created_at: day.all_day)
                          .includes(ticket_order: { ticket_listing: :show })
    by_show = orders.group_by(&:ticket_listing)
    bought = Ticket::SOLD_STATUSES + %w[exchanged]
    tickets = orders.sum { |o| o.tickets.count { |t| bought.include?(t.status) } }
    sales = orders.sum { |o| o.subtotal_cents - o.discount_cents }
    stats = Ticketing::ListingStats.for(by_show.keys)
    items = TicketOrderItem.where(ticket_order_id: orders.map(&:id), status: TicketOrderItem::SOLD_STATUSES).to_a
    products_sold = items.sum(&:quantity)
    product_sales = items.sum(&:price_cents)
    # The date on its own small line over the title, so a long title has the
    # whole cell (it wrapped to three lines beside the date).
    label = lambda do |listing|
      %(<span style="display:block;font-size:12px;color:#6b7280">#{listing.show.date_and_time.strftime('%a %b %-d')}</span>#{h(listing.display_title)})
    end
    yesterday_rows = by_show.sort_by { |l, _| l.show.date_and_time }.map do |listing, os|
      ids = os.map(&:id).to_set
      count = os.sum { |o| o.tickets.count { |t| bought.include?(t.status) } }
      mine = items.select { |i| ids.include?(i.ticket_order_id) }
      s = stats[listing.id]
      [ label.call(listing), count.to_s, mine.any? ? mine.sum(&:quantity).to_s : "—", money(os.sum { |o| o.subtotal_cents - o.discount_cents }),
        sold_count(s) ]
    end
    yesterday_rows << { cells: [ "Total", tickets.to_s, products_sold.positive? ? products_sold.to_s : "—", money(sales), "" ] } if yesterday_rows.size > 1
    # No products sold that day: no Products column, one less to squeeze.
    head = [ "Show", "Sold", "Products", "Sales", "Now" ]
    unless products_sold.positive?
      head.delete_at(2)
      yesterday_rows = yesterday_rows.map { |row| row.is_a?(Hash) ? row.merge(cells: row[:cells].dup.tap { |c| c.delete_at(2) }) : row.dup.tap { |c| c.delete_at(2) } }
    end
    refund_rows = refunds.group_by { |r| r.ticket_order.ticket_listing }.sort_by { |l, _| l.show.date_and_time }.map do |listing, rs|
      [ label.call(listing), rs.sum { |r| r.ticket_ids.size }.to_s, money(rs.sum(&:amount_cents)) ]
    end
    {
      date_label: day.strftime("%A, %B %-d"),
      tickets_sold: tickets, ticket_sales: money(sales),
      products_sold: products_sold.positive? ? ActionController::Base.helpers.pluralize(products_sold, "product") : "",
      product_sales: money(product_sales),
      refunded: refunds.any? ? money(refunds.sum(:amount_cents)) : "",
      yesterday_table: yesterday_rows.any? ? table(head, yesterday_rows) : "<p>No sales that day.</p>",
      refunds_table: refund_rows.any? ? %(<h3 style="font-size:15px;margin:24px 0 8px">Refunded</h3>#{table([ 'Show', 'Tickets', 'Refunded' ], refund_rows)}) : "",
      anything: orders.any? || refunds.any?
    }
  end

  # A type's price in the email's table: Pay what you can reads its minimum.
  def self.tier_price_words(tier)
    if tier.pay_what_you_can?
      return tier.price_cents.to_i.positive? ? "Pay what you can, from #{money(tier.price_cents)}" : "Pay what you can"
    end

    tier.price_cents.zero? ? "Free" : money(tier.price_cents)
  end
end
