# frozen_string_literal: true

module Sales
  # Nightly: posts anything missed for the organizations that have a rep,
  # then compares the fees commission was worked out on with CocoScout's own
  # ledger. Only sales, since that is where both say the same thing.
  class CommissionCheck
    Difference = Data.define(:organization, :counted_cents, :ledger_cents)

    def self.run!
      Organization.where(id: SalesAssignment.select(:organization_id)).find_each.filter_map do |organization|
        CommissionPoster.rebuild!(organization, since: 3.days.ago)
        difference(organization)
      end.each do |found|
        Rails.logger.error("[Sales::CommissionCheck] organization #{found.organization.id}: commission counted #{found.counted_cents} cents of fees, the ledger has #{found.ledger_cents}")
      end
    end

    def self.difference(organization)
      counted = ledger = 0
      SalesAssignment.where(organization: organization).find_each do |assignment|
        range = assignment.starts_on.beginning_of_day..(assignment.ends_on || Date.current).end_of_day
        counted += CommissionEntry.where(organization: organization, kind: "sale", earned_at: range).sum(:fee_cents)
        ledger += CocoScoutLedgerEntry.where(organization: organization, entry_type: %w[ticket_fee course_fee], occurred_at: range).sum(:amount_cents)
      end
      Difference.new(organization, counted, ledger) unless counted == ledger
    end
  end
end
