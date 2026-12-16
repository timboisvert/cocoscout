# frozen_string_literal: true

# Whether to move money from Stripe to the bank now, and how much. Two
# numbers that answer different questions and are never merged (Tim,
# 2026-12-16):
#
#   can   the most that can safely leave Stripe (StripeCanMove)
#   must  what the bank needs (BankMustMove); nil when something it
#         needs hasn't been entered
#
# A bill raises must and never lowers can. When the bank needs more than
# Stripe can spare, what can go still goes, and the rest is named as a
# shortfall to cover some other way.
class StripeWithdrawalPlan
  # Money that could cover a shortfall later: when it could reach the bank.
  Later = Data.define(:label, :cents, :in_bank_on)

  def initialize(money:, bank: CompanyBank.current, now: Time.current)
    @money = money
    @now = now
    @can = money.can_move
    @must = BankMustMove.new(money: money, bank: bank, now: now)
  end

  attr_reader :can, :must

  #   :unasked  Stripe hasn't given its available balance
  #   :unknown  something the bank's side needs hasn't been entered
  #   :choice   the bank has enough; moving any of it is a choice
  #   :covered  the bank needs some, and Stripe can spare it
  #   :partly   the bank needs more than can move
  #   :none     the bank needs some, and nothing can move
  def state
    return :unasked unless can.known?
    return :unknown unless must.known?
    return :choice if must.cents.zero?
    return :none unless can.any?

    shortfall_cents.positive? ? :partly : :covered
  end

  # What the bank still needs after everything that can move has.
  def shortfall_cents
    return 0 unless can.known? && must.known?

    [ must.cents - (can.any? ? can.cents : 0), 0 ].max
  end

  # What to withdraw, or nil when it's a choice or can't be told.
  def suggested_cents
    case state
    when :covered then [ must.cents, StripeCanMove::LEAST_PAYOUT_CENTS ].max
    when :partly then can.cents
    end
  end

  # -- Timing: a withdrawal made today against the bills that come first.

  def arrives_on = @money.business_days_after(today, BankMustMove::PAYOUT_BUSINESS_DAYS)

  # Bills that leave the bank before a withdrawal made today is sure to be
  # there. One due the day it arrives could go out first, so it counts.
  def bills_first = must.next_bills.select { |bill| bill.due_on <= arrives_on }

  # How far short the bank is of every bill due by then, or nil when its
  # balance hasn't been entered. The least to keep isn't a bill, so it isn't
  # counted here.
  def short_before_it_arrives_cents
    must.bank.balance_cents && [ -must.bank_on(arrives_on), 0 ].max
  end

  # Ours that could cover a shortfall with a later withdrawal.
  def later
    rows = can.arriving.filter_map do |day|
      Later.new(label: "Ours that's still settling in Stripe", cents: day.ours_cents, in_bank_on: bank_day(day.on)) if day.on
    end
    if @money.usage_so_far_cents.positive?
      rows << Later.new(label: "#{today.strftime('%B')}'s usage bills, so far", cents: @money.usage_so_far_cents, in_bank_on: bank_day(@money.usage_lands_on))
    end
    rows += @money.coming_in.filter_map do |bill|
      Later.new(label: "#{bill.invoice.organization.name}'s bill", cents: bill.cents, in_bank_on: bank_day(bill.lands_on)) if bill.lands_on
    end
    rows.sort_by(&:in_bank_on)
  end

  private

  def today = @now.in_time_zone.to_date
  def bank_day(day) = @money.business_days_after([ day, today ].max, BankMustMove::PAYOUT_BUSINESS_DAYS)
end
