# frozen_string_literal: true

# The accounts every organization's books start with. Keys are what the code
# posts to; names are what a theater would read if it ever opens its books —
# plain words ("Money owed to you"), never "A/R".
#
# Accounts are created on first use (ensure!), so existing orgs need no
# backfill and an org that never touches money never gets a chart.
class ChartOfAccounts
  SYSTEM = {
    bank: { code: "1000", name: "Bank", type: "asset" },
    cocoscout_balance: { code: "1010", name: "CocoScout balance", type: "asset" },
    door_cash: { code: "1020", name: "Door cash", type: "asset" },
    owed_to_you: { code: "1100", name: "Money owed to you", type: "asset" },
    advances: { code: "1200", name: "Advances to performers", type: "asset" },
    you_owe: { code: "2000", name: "Money you owe", type: "liability" },
    credit_card: { code: "2010", name: "Credit card", type: "liability" },
    owed_to_payees: { code: "2100", name: "Owed to performers and staff", type: "liability" },
    tips_owed: { code: "2110", name: "Tips owed to staff", type: "liability" },
    owed_to_contractors: { code: "2120", name: "Owed to contractors", type: "liability" },
    advance_ticket_sales: { code: "2200", name: "Tickets sold for upcoming shows", type: "liability" },
    advance_product_sales: { code: "2210", name: "Products sold for upcoming shows", type: "liability" },
    pass_credits_unused: { code: "2220", name: "Pass credits not yet used", type: "liability" },
    # What's still good on gift certificates: each one's value when it's
    # issued with what was paid for it recorded (BooksOutsidePoster), less
    # what they paid for tickets. One issued before 2026-12-13 counts once its
    # page records what was paid for it.
    gift_certificates_outstanding: { code: "2230", name: "Gift certificates outstanding", type: "liability" },
    # A season or a multi-show pass paid over time (1.7): each payment waits
    # here until the last one, when the sale is recorded. Not paid off, it's
    # refunded or kept, by the organization's setting.
    payments_on_seats_held: { code: "2240", name: "Payments on seats held", type: "liability" },
    tax_to_remit: { code: "2300", name: "Tax to pay the government", type: "liability" },
    owner_equity: { code: "3000", name: "Owner's equity", type: "equity" },
    retained_earnings: { code: "3100", name: "Retained earnings", type: "equity" },
    ticket_income: { code: "4000", name: "Ticket income", type: "income" },
    # What gift certificates the organization issued took off ticket prices
    # (1.7): a discount, so it counts against income. Nothing is posted when
    # one is issued (TicketGiftCertificates.used_lines).
    certificates_used: { code: "4005", name: "Certificates used", type: "income", subtype: "contra" },
    product_income: { code: "4010", name: "Product income", type: "income" },
    unused_pass_income: { code: "4020", name: "Unused pass credits", type: "income" },
    seat_payments_kept: { code: "4025", name: "Payments kept on seats not paid off", type: "income" },
    membership_dues: { code: "4030", name: "Membership dues", type: "income" },
    contract_income: { code: "4100", name: "Rental and contract income", type: "income" },
    course_income: { code: "4200", name: "Course income", type: "income" },
    sponsorship_income: { code: "4300", name: "Sponsorship", type: "income" },
    donation_income: { code: "4310", name: "Donations", type: "income" },
    grant_income: { code: "4320", name: "Grants", type: "income" },
    # Goods and services given, at the value the organization states, and
    # the same value used: no money moves (Ticketing::Donations.record!).
    in_kind_income: { code: "4340", name: "Donated goods and services", type: "income" },
    bar_income: { code: "4400", name: "Bar and concessions", type: "income" },
    merchandise_income: { code: "4410", name: "Merchandise", type: "income" },
    membership_income: { code: "4420", name: "Memberships", type: "income" },
    fundraising_income: { code: "4330", name: "Fundraising events", type: "income" },
    other_income: { code: "4900", name: "Other income", type: "income" },
    # What was bought to sell: the bar's stock and the merch table's.
    bar_purchases: { code: "5020", name: "Bar purchases", type: "expense" },
    merchandise_purchases: { code: "5030", name: "Merchandise purchases", type: "expense" },
    performer_pay: { code: "5000", name: "Performer pay", type: "expense" },
    instructor_pay: { code: "5050", name: "Instructor pay", type: "expense" },
    contractor_pay: { code: "5060", name: "Paid to contractors", type: "expense" },
    staff_pay: { code: "5100", name: "Staff pay", type: "expense" },
    venue: { code: "5200", name: "Venue", type: "expense" },
    utilities: { code: "5210", name: "Utilities", type: "expense" },
    repairs: { code: "5220", name: "Repairs and maintenance", type: "expense" },
    production_costs: { code: "5300", name: "Production", type: "expense" },
    marketing: { code: "5400", name: "Marketing", type: "expense" },
    supplies: { code: "5310", name: "Supplies", type: "expense" },
    travel: { code: "5320", name: "Travel", type: "expense" },
    food_and_drink: { code: "5330", name: "Food and drink", type: "expense" },
    licensing: { code: "5340", name: "Licensing and rights", type: "expense" },
    insurance: { code: "5350", name: "Insurance", type: "expense" },
    professional_services: { code: "5360", name: "Accounting and legal", type: "expense" },
    fundraising_costs: { code: "5450", name: "Fundraising costs", type: "expense" },
    in_kind_costs: { code: "5460", name: "Donated goods and services used", type: "expense" },
    equipment: { code: "5500", name: "Tech and equipment", type: "expense" },
    ticketing_fees: { code: "5600", name: "Ticketing and card fees", type: "expense" },
    # Buyer-paid fees offset the fees line, so passing fees on nets to zero.
    fees_paid_by_buyers: { code: "5610", name: "Fees paid by buyers", type: "expense", subtype: "contra" },
    bank_fees: { code: "5620", name: "Bank fees", type: "expense" },
    course_fees: { code: "5630", name: "Course platform and card fees", type: "expense" },
    software: { code: "5700", name: "Software and subscriptions", type: "expense" },
    other_expenses: { code: "5900", name: "Other expenses", type: "expense" }
  }.freeze

  # Create whichever system accounts the org doesn't have yet. Idempotent and
  # race-safe (the unique index settles concurrent first posts).
  def self.ensure!(organization)
    existing = organization.ledger_accounts.where.not(key: nil).pluck(:key)
    missing = SYSTEM.keys.map(&:to_s) - existing
    return if missing.empty?

    now = Time.current
    rows = missing.map do |key|
      spec = SYSTEM.fetch(key.to_sym)
      { organization_id: organization.id, key: key, code: spec[:code], name: spec[:name],
        account_type: spec[:type], subtype: spec[:subtype], system: true, active: true,
        created_at: now, updated_at: now }
    end
    LedgerAccount.insert_all(rows, unique_by: %i[organization_id code])
  end

  # A system account's name follows this list: when one is renamed here
  # ("Equipment" became "Tech and equipment"), the rows catch up.
  def self.rename!(organization)
    organization.ledger_accounts.where(system: true).where.not(key: nil).find_each do |account|
      spec = SYSTEM[account.key.to_sym]
      account.update_column(:name, spec[:name]) if spec && account.name != spec[:name]
    end
  end

  # The org's account for a system key, creating the chart on first use.
  def self.account(organization, key)
    key = key.to_s
    raise ArgumentError, "unknown account #{key}" unless SYSTEM.key?(key.to_sym)

    organization.ledger_accounts.find_by(key: key) || begin
      ensure!(organization)
      organization.ledger_accounts.find_by!(key: key)
    end
  end
end
