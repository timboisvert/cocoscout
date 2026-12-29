# frozen_string_literal: true

# An upgrade the buyer pays for by card (Tim, 2026-12-28). The difference is
# an invoice to the buyer, paid on its page like any invoice (its money and
# its books are the invoice's: ticket income for the show). When it is paid
# the tickets change (TicketOrderExchange, settled "invoice"), and the buyer
# gets the new ones.
#
#   request!       writes the invoice and emails it
#   invoice_paid!  changes the tickets (Invoice#receive! calls it)
#   retry!         the same again for one that was paid but could not change
#   cancel!        takes back one still waiting; its invoice is voided
#
# No seat is held while the invoice is out. If the seats of the new type are
# gone when it is paid, the upgrade is stuck, and the order's page says so.
class TicketUpgrades
  class Error < StandardError; end

  def self.request!(order, target:, ticket_ids:, chosen_tiers:, by:, email_them: true, outside_policy: false)
    raise Error, "Add the buyer's email to the order first, so the link has somewhere to go." if order.buyer_email.blank?
    raise Error, "An upgrade for this order is already waiting to be paid." if order.ticket_upgrades.open.exists?

    plan = TicketOrderExchange.plan(order, target: target, ticket_ids: ticket_ids, chosen_tiers: chosen_tiers, outside_policy: outside_policy)
    raise Error, "These tickets don't cost more, so there is nothing to pay." unless plan.upgrade?
    if plan.difference_cents.positive?
      raise Error, "Some of these tickets become cheaper and some cost more. Change them in two steps, so each difference is settled on its own."
    end

    upgrade = nil
    TicketUpgrade.transaction do
      upgrade = order.ticket_upgrades.create!(organization: order.organization, to_listing: target, created_by: by,
                                              ticket_ids: plan.tickets.map(&:id), chosen_tiers: chosen_tiers.to_h.transform_keys(&:to_s),
                                              amount_cents: plan.upgrade_cents, email_them: email_them, outside_policy: outside_policy)
      upgrade.update!(invoice: build_invoice(upgrade, plan, by))
    end
    InvoiceDelivery.send_invoice!(upgrade.invoice, sender: by)
    upgrade
  rescue TicketOrderExchange::Error => e
    raise Error, e.message
  end

  # One line, for all the tickets changing.
  def self.build_invoice(upgrade, plan, by)
    order = upgrade.ticket_order
    target = upgrade.to_listing
    show = target.show
    types = plan.rows.map { |row| row.tier.name }.uniq.to_sentence
    invoice = order.organization.invoices.new(
      bill_to_name: order.buyer_name.presence || order.buyer_email, bill_to_email: order.buyer_email,
      issued_on: Date.current, due_on: [ show.date_and_time.to_date, Date.current ].max, category_key: "tickets",
      production: target.production, show: show, created_by: by, pay_by_card: true, pay_by_bank: false, pay_by_check: false, reminders: "none",
      memo: "Your tickets change to #{types} when this is paid. Order #{order.code}."
    )
    invoice.invoice_lines.build(description: "Upgrade to #{types}: #{plan.rows.size} #{'ticket'.pluralize(plan.rows.size)}, #{target.display_title}, " \
                                             "#{show.date_and_time.strftime('%A, %B %-d, %Y at %-l:%M %p')}",
                                quantity: 1, unit_cents: plan.upgrade_cents)
    invoice.save!
    invoice
  end

  def self.invoice_paid!(upgrade)
    return unless upgrade&.status.in?(%w[waiting stuck])

    change!(upgrade)
  end

  def self.retry!(upgrade)
    raise Error, "This upgrade is #{upgrade.status}." unless upgrade.stuck?

    change!(upgrade)
    raise Error, upgrade.problem if upgrade.stuck?

    upgrade
  end

  def self.cancel!(upgrade)
    raise Error, "This upgrade was already paid for." unless upgrade.waiting? && upgrade.invoice&.paid_cents.to_i.zero?

    upgrade.update!(status: "canceled")
    upgrade.invoice&.void!("The upgrade was canceled")
    upgrade
  end

  # A voided invoice takes its upgrade with it.
  def self.invoice_voided!(upgrade)
    upgrade.update!(status: "canceled") if upgrade&.waiting?
  end

  def self.change!(upgrade)
    exchange = TicketOrderExchange.exchange!(upgrade.ticket_order, target: upgrade.to_listing, ticket_ids: upgrade.ticket_ids, chosen_tiers: upgrade.tiers,
                                                                   by: upgrade.created_by, email_them: upgrade.email_them, outside_policy: true, settle: "invoice")
    upgrade.update!(status: "done", ticket_exchange: exchange, problem: nil)
  rescue TicketOrderExchange::Error => e
    upgrade.update!(status: "stuck", problem: e.message)
  end

  private_class_method :build_invoice, :change!
end
