# frozen_string_literal: true

# Benefit tickets (1.6, Nonprofits): a ticket whose price is part ticket,
# part donation, for a gala or a benefit. The organization says what each
# buyer receives (TicketTier#benefit_value_cents); the rest of what the
# buyer pays is a donation.
#
# The box office allows it (TicketingProfile#benefit_tickets_enabled, off
# for every organization), and only a nonprofit's can. With it off, a
# ticket type's value is kept and does nothing: its tickets sell as plain
# tickets.
#
# What it changes about a sale:
#   - each ticket keeps the value it was sold with (Ticket#benefit_value_cents);
#   - sales tax is on the value, not the price (TaxCalculator.for_ticket);
#   - in Books the donation part is Donations, not ticket income (sync!);
#   - the buyer's receipt states what was paid, the value received, and
#     the donation, with the sentence the IRS requires (receipt);
#   - the donation is on the buyer's year-end letter (DonorYear).
class BenefitTickets
  Receipt = Struct.new(:paid_cents, :value_cents, :donation_cents, :sentence, keyword_init: true)

  def self.allowed?(organization)
    organization.nonprofit_status.nonprofit? && TicketingProfile.for(organization).benefit_tickets_enabled?
  end

  # The value a new ticket of this type is sold with, or nil for a plain ticket.
  def self.value_for(tier)
    value = tier&.base_tier&.benefit_value_cents
    return unless value

    organization = tier.ticket_listing&.organization || tier.production_ticketing&.organization
    value if organization && allowed?(organization)
  end

  # What sales tax is worked out on: the value received, never the donation.
  def self.taxable_cents(tier, base_cents)
    value = value_for(tier)
    value ? [ base_cents, value ].min : base_cents
  end

  # The date's benefit tickets that count: sold here, for money.
  def self.tickets(listing) = TicketSalesSync.paid_tickets(listing).where.not(tickets: { benefit_value_cents: nil })

  DONATION_SQL = "GREATEST(tickets.price_cents - tickets.discount_cents - tickets.benefit_value_cents, 0)"

  # The donation part of a date's benefit tickets, as it stands now.
  def self.donation_cents(listing) = tickets(listing).sum(Arel.sql(DONATION_SQL)).to_i

  # Keeps Books in step after a sale, a refund, or a move to another date:
  # whatever changed since the last time moves between ticket money and
  # Donations. Each change is its own entry, so nothing posted is ever
  # edited, and a date already over moves it out of Ticket income.
  # Returns the donation part as it stands.
  def self.sync!(listing)
    organization = listing.organization
    now = donation_cents(listing)
    posted = posted_cents(listing)
    return now if now == posted

    delta = now - posted
    dims = { show: listing.show, production: listing.production }
    today = Time.current.in_time_zone(organization.time_zone.presence || "UTC").to_date
    LedgerPosting.post!(organization: organization, source: listing, kind: "benefit_#{entries(listing).count + 1}",
                        entry_date: today, cash_date: today, memo: "Benefit tickets, the donation part: #{listing.display_title}",
                        lines: [
                          { account: (listing.released_at ? :ticket_income : :advance_ticket_sales), amount_cents: delta, **dims },
                          { account: :donation_income, amount_cents: -delta, **dims }
                        ])
    now
  end

  def self.entries(listing)
    JournalEntry.where(source_type: listing.class.polymorphic_name, source_id: listing.id).where("kind LIKE 'benefit_%'")
  end

  def self.posted_cents(listing)
    account = listing.organization.ledger_accounts.find_by(key: "donation_income")
    return 0 unless account

    -JournalLine.where(journal_entry_id: entries(listing).select(:id), ledger_account_id: account.id).sum(:amount_cents)
  end

  # What an order's receipt says about its benefit tickets, or nil when it has none.
  def self.receipt(order)
    tickets = order.tickets.where(status: Ticket::SOLD_STATUSES).where.not(benefit_value_cents: nil).select { |ticket| ticket.benefit_donation_cents.positive? }
    return if tickets.empty?

    donation = tickets.sum(&:benefit_donation_cents)
    Receipt.new(paid_cents: tickets.sum { |ticket| ticket.price_cents - ticket.discount_cents }, value_cents: tickets.sum(&:benefit_value_cents),
                donation_cents: donation, sentence: order.organization.nonprofit_status.benefit_sentence(deductible_cents: donation))
  end
end
