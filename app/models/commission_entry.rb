# frozen_string_literal: true

# What a rep earned, or gave back, on one thing CocoScout was paid a fee
# for. Posted by Sales::CommissionPoster from the record itself.
#
# One row for each source, kind, and month. A month that has closed never
# changes: when something in it changes later, the difference is a row in
# the month that is open. So a source's rows always add up to what it earns.
class CommissionEntry < ApplicationRecord
  KINDS = { "sale" => "Sold", "refund" => "Refunded", "dispute" => "Disputed", "email_credits" => "Email credits" }.freeze

  belongs_to :organization, optional: true
  belongs_to :sales_rep
  belongs_to :source, polymorphic: true, optional: true

  validates :kind, inclusion: { in: KINDS.keys }

  scope :for_month, ->(month) { where(month: month.beginning_of_month) }

  # Makes a source's rows of one kind add up to this fee, at this rate.
  # A fee of zero takes back whatever is there.
  def self.restate!(source:, kind:, rep:, organization:, fee_cents:, percent:, earned_at:, units: 0)
    rows = where(source_type: source.class.polymorphic_name, source_id: source.id, kind: kind).lock.to_a
    return if rows.empty? && fee_cents.to_i.zero?

    rep ||= rows.last.sales_rep
    percent ||= rows.last.percent
    month = CommissionMonth.counting_month(rep, earned_at.to_date)
    closed, open = rows.partition { |row| CommissionMonth.closed?(row.sales_rep, row.month) }
    fee = fee_cents.to_i - closed.sum(&:fee_cents)
    commission = (fee_cents.to_i * percent / 100.0).round - closed.sum(&:commission_cents)
    sold = units - closed.sum(&:units)
    row = open.find { |one| one.month == month } || open.first
    (open - [ row ]).each(&:destroy!)
    return row&.destroy! if fee.zero? && commission.zero?

    row ||= new(source_type: source.class.polymorphic_name, source_id: source.id, kind: kind)
    row.update!(sales_rep: rep, organization: organization, organization_name: organization.name, month: month, earned_at: earned_at,
                fee_cents: fee, percent: percent, commission_cents: commission, units: sold)
  end
end
