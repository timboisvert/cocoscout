# frozen_string_literal: true

# Marks one sales tax return paid, or takes that back (the walk-through's
# last step). It does exactly what "Mark paid" always did, once per rate in
# the return: a SalesTaxRemittance, which posts the payment to the books and
# stops that period's tax being set aside. Nothing here moves money: the
# organization paid the agency from its own bank.
class SalesTaxReturnPayment
  Result = Data.define(:remittances, :released_cents)

  # amount_cents: what the organization says it paid, register and outside
  # tax included; the books take it out of "Tax to pay the government".
  def self.record!(organization:, the_return:, amount_cents:, paid_on:, reference: nil, by: nil)
    set_aside_before = SalesTaxSetAside.cents(organization)
    made = SalesTaxRemittance.transaction do
      shares(the_return, amount_cents).map do |rate_bps, cents|
        organization.sales_tax_remittances.create!(
          tax_name: the_return.tax_name, rate_bps: rate_bps, basis: the_return.tax.basis,
          period_start: the_return.period_start, period_end: the_return.period_end,
          amount_cents: cents, paid_on: paid_on, reference: reference.presence, recorded_by: by
        )
      end
    end
    SalesTaxReturnNotices.retract(the_return)
    Result.new(remittances: made, released_cents: [ set_aside_before - SalesTaxSetAside.cents(organization), 0 ].max)
  end

  # Undo: the payments made for exactly this return go, the books take the
  # entries back, and its tax is set aside again.
  def self.undo!(the_return)
    SalesTaxRemittance.transaction { the_return.own_remittances.each(&:destroy!) }
  end

  # [[rate_bps, cents], …]: one payment per rate in the return that has none
  # yet, each given its own tax; the last takes whatever else was paid (the
  # register's tax, tax on tickets other sites sold, a late charge). A return
  # with no rate of its own (a register's) gets one payment at rate 0.
  def self.shares(the_return, amount_cents)
    covered = the_return.remittances.map(&:rate_bps)
    wants = the_return.lines.select(&:rated?).group_by(&:rate_bps)
                      .transform_values { |lines| [ lines.sum(&:to_pay_cents), 0 ].max }
                      .reject { |rate, _| covered.include?(rate) }.to_a
    return [ [ 0, amount_cents ] ] if wants.empty?

    remaining = amount_cents
    wants.each_with_index.map do |(rate, want), index|
      cents = index == wants.size - 1 ? remaining : [ want, remaining ].min
      remaining -= cents
      [ rate, cents ]
    end
  end

  private_class_method :shares
end
