# frozen_string_literal: true

# When a books check finds an account that disagrees with the records behind
# it, the books are restated from those records: the records are what
# happened, and the books only summarize them (Tim, 2026-12-28: "Checks are
# one thing, healing it in the screen is another"). Each restatement is an
# ordinary posting (LedgerPosting reverses what stood and writes what is
# true), so nothing in the books is edited or lost.
#
#   Owed to performers and staff — each payee whose books differ from their
#       payout ledger has every ledger row posted again, and an entry whose
#       row is gone is taken back.
#   CocoScout balance — every cash ledger row the books post from the row
#       (BooksPoster) is posted again.
#   Tax to pay the government — a settled day whose register has changed
#       since it was settled (a late sale arriving from the register) is
#       posted again from the register as it is now.
#
# What a ticket order posted is left alone: ticketing posts from its own
# services, and a disagreement there needs a person to read it.
class BooksHeal
  def self.heal!(organization, mismatches)
    accounts = mismatches.map { |mismatch| mismatch.account.to_s }
    owed!(organization) if accounts.include?("owed_to_payees")
    cash!(organization) if accounts.include?("cocoscout_balance")
    settled_days!(organization) if accounts.include?("tax_to_remit")
  end

  def self.owed!(organization)
    account = ChartOfAccounts.account(organization, :owed_to_payees)
    books = JournalLine.where(ledger_account_id: account.id).group(:payee_type, :payee_id).sum(:amount_cents)
    ledger = PayoutLedgerEntry.where(organization: organization).group(:payee_type, :payee_id).sum(:amount_cents)
    (books.keys | ledger.keys).each do |payee_type, payee_id|
      next if -books[[ payee_type, payee_id ]].to_i == ledger[[ payee_type, payee_id ]].to_i

      rows = PayoutLedgerEntry.where(organization: organization, payee_type: payee_type, payee_id: payee_id)
      rows.find_each { |row| BooksPoster.post!(row) }
      # An entry left standing for a row that is gone.
      JournalEntry.live.where(organization_id: organization.id, source_type: "PayoutLedgerEntry", kind: "owed")
                  .where(id: JournalLine.where(ledger_account_id: account.id, payee_type: payee_type, payee_id: payee_id).select(:journal_entry_id))
                  .where.not(source_id: rows.select(:id))
                  .find_each { |entry| LedgerPosting.reverse!(entry) }
    end
  end

  def self.cash!(organization)
    OrgCashEntry.where(organization: organization).find_each { |row| BooksPoster.post!(row) }
  end

  # Settled days whose sales tax in the books is not the register's.
  def self.settled_days!(organization)
    account = ChartOfAccounts.account(organization, :tax_to_remit)
    register = RegisterSalesTax.taxed_by_date(organization)
    books = JournalLine.where(ledger_account_id: account.id).joins(:journal_entry)
                       .where(journal_entries: { source_type: "SettlementDay" }).group("journal_entries.source_id").sum(:amount_cents)
    SettlementDay.settled.where(organization_id: organization.id).find_each do |record|
      SettlementPoster.post!(record) unless -books[record.id].to_i == register[record.date].to_i
    end
  end

  private_class_method :owed!, :cash!, :settled_days!
end
