# frozen_string_literal: true

# Superadmin Finances, Must move: what's typed in about the company's bank
# (its balance, the least to keep there, how far ahead to look) and the
# bills about to leave it. Nothing here moves money.
module Superadmin
  class CompanyBankController < FinancesController
    def update
      balance, least = params.values_at(:balance, :least).map { |value| cents(value) }
      through = day(params[:through])
      if [ balance, least, through ].include?(:unreadable) || least.to_i.negative?
        redirect_to finances_path, alert: "That wasn't saved. Enter amounts like 1,250.00, and choose the day from the calendar."
        return
      end
      if through && through < Date.current
        redirect_to finances_path, alert: "That wasn't saved. The day to look ahead to has already passed."
        return
      end

      CompanyBank.save!(balance_cents: balance, least_cents: least, through_on: through, keep_balance: balance.nil? && CompanyBank.current.earlier?)
      redirect_to finances_path, notice: "Saved."
    end

    # Adds a bill, or corrects one: an expected one (by the bill it was
    # carried from and its day) or one added before.
    def save_bill
      row = find_bill
      amount = cents(params[:amount])
      due = day(params[:due_on])
      row.assign_attributes(vendor: params[:vendor].to_s.squish, amount_cents: amount.is_a?(Integer) ? amount : nil, due_on: due.is_a?(Date) ? due : nil, removed_at: nil)
      if row.save
        redirect_to finances_path, notice: "Saved #{row.vendor}, #{helpers.usd(row.amount_cents)} on #{row.due_on.strftime('%B %-d')}."
      else
        redirect_to finances_path, alert: "That bill wasn't saved. It needs who it's from, an amount over $0, and the day it leaves the bank."
      end
    end

    # One that isn't coming. An expected one is remembered as removed, or it
    # would be expected again on the next load.
    def remove_bill
      row = find_bill
      if row.expected_from_id
        row.vendor ||= row.expected_from.vendor
        row.amount_cents ||= CompanyUpcomingBills.leaves_bank_cents(row.expected_from)
        row.due_on ||= row.expected_on
        row.update!(removed_at: Time.current)
      else
        row.destroy!
      end
      redirect_to finances_path, notice: "Removed #{row.vendor}. It no longer counts in what must move."
    end

    # Back to what was expected: a correction dropped, or a removed one put back.
    def undo
      row = CompanyUpcomingBill.where.not(expected_from_id: nil).find(params[:id])
      row.destroy!
      redirect_to finances_path, notice: "#{row.vendor} is back to what's expected from its last bill."
    end

    # A withdrawal that is already in the balance entered, so it is no
    # longer counted as on its way too. And back again.
    def arrived
      line = StripeBalanceTransaction.where(category: %w[payout_to_bank added_from_bank]).find(params[:id])
      CompanyBank.arrived!(line.id)
      redirect_to finances_path, notice: "#{helpers.usd(line.net_cents.abs)} is counted as already in the bank's balance.", status: :see_other
    end

    def not_arrived
      line = StripeBalanceTransaction.find(params[:id])
      CompanyBank.not_arrived!(line.id)
      redirect_to finances_path, notice: "#{helpers.usd(line.net_cents.abs)} is counted as on its way again.", status: :see_other
    end

    private

    def find_bill
      return CompanyUpcomingBill.find(params[:id]) if params[:id].present?
      return CompanyUpcomingBill.new if params[:expected_from_id].blank?

      expense = CompanyExpense.confirmed.find(params[:expected_from_id])
      CompanyUpcomingBill.find_or_initialize_by(expected_from: expense, expected_on: Date.iso8601(params.expect(:expected_on)))
    end

    # Dollars typed in, as cents. Blank is nil; what can't be read is
    # :unreadable, never a guess.
    def cents(value)
      text = value.to_s.delete("$, ")
      return nil if text.empty?

      text.match?(/\A-?\d+(\.\d{1,2})?\z/) ? (text.to_d * 100).to_i : :unreadable
    end

    def day(value)
      value.present? ? Date.iso8601(value.to_s) : nil
    rescue Date::Error
      :unreadable
    end
  end
end
