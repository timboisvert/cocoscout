# frozen_string_literal: true

# Once a day (Tim, 2026-11-22): everyone an organization has paid personally
# this year who isn't on its staff, has reached PerformerW9Requester::
# REQUEST_AT_CENTS, and has no W-9 there is requested for one; anyone already
# requested whose W-9 still isn't in is reminded once a week. Staff have their
# own request and reminders (StaffW9Requester, W9RemindersJob).
#
# Through January the year just ended is swept too (Tim, 2026-12-24): that
# is when its W-9s are needed, with 1099s due at the end of the month. It
# used to stop on January 1. A finished year only wants a W-9 from someone
# who reached the 1099 amount itself: the request amount is a head start
# for a year still running.
class PerformerW9SweepJob < ApplicationJob
  queue_as :background

  REMIND_EVERY = 7.days

  def perform(now: Time.current)
    self.class.years(now).each { |year| sweep_year(year, now) }
  end

  # The years with W-9s still wanted: this one, and in January the last.
  def self.years(now) = now.month == 1 ? [ now.year - 1, now.year ] : [ now.year ]

  def self.wanted_at_cents(year, now)
    year < now.year ? TaxForm1099.threshold_cents(year) : PerformerW9Requester::REQUEST_AT_CENTS
  end

  private

  def sweep_year(year, now)
    start = now.change(year: year).beginning_of_year
    year_range = start..[ start.end_of_year, now ].min
    # Everyone paid personally this year: through a payout run (ledger), or a
    # contract payment paid by hand, which leaves no ledger entry.
    org_ids = PayoutLedgerEntry.where(entry_type: "payout", payee_type: "Person", occurred_at: year_range).distinct.pluck(:organization_id) |
              Contract.joins(:contract_payments)
                      .where(contract_payments: { direction: "outgoing", status: "paid", payment_method: ContractPayment::OFFLINE_PAYOUT_METHODS,
                                                  paid_date: year_range.begin.to_date..year_range.end.to_date })
                      .distinct.pluck(:organization_id)
    Organization.where(id: org_ids).find_each do |organization|
      sweep(organization, year, now)
    rescue StandardError => e
      Rails.logger.error("[PerformerW9SweepJob] organization #{organization.id}: #{e.class}: #{e.message}")
    end
  end

  def sweep(organization, year, now)
    earnings = Tax::YearEarnings.for(organization, year)
    due = earnings.select { |_, result| result.net_cents >= self.class.wanted_at_cents(year, now) }
    return if due.empty?

    staff_ids = organization.organization_staff_members.active.where(person_id: due.keys).pluck(:person_id).to_set
    with_w9 = organization.w9_submissions.current.where(person_id: due.keys).pluck(:person_id).to_set
    requests = W9Request.where(organization: organization, person_id: due.keys).index_by(&:person_id)

    Person.where(id: due.keys - staff_ids.to_a - with_w9.to_a).includes(:user).find_each do |person|
      next unless PerformerW9Requester.requestable?(person)

      request = requests[person.id]
      next if request && request.last_sent_at > now - REMIND_EVERY

      PerformerW9Requester.call(organization: organization, person: person, paid_cents: due[person.id].net_cents,
                                tax_year: year, reminder: request.present?, now: now)
    end
  end
end
