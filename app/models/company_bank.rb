# frozen_string_literal: true

# What superadmin Finances knows about the bank account CocoScout's money
# goes to (Coco Runs Everything's): only what Tim types in. No bank is
# connected (Tim, 2026-12-16), so every figure here is nil until it's
# entered, and nothing is ever assumed in its place.
#
#   balance_cents  what was in the bank, on entered_on
#   least_cents    the least he wants kept there ($0 is an answer)
#   through_on     how far ahead to look, when he chose a day himself
class CompanyBank
  KEYS = { balance: "company_bank_balance_cents", entered_on: "company_bank_balance_entered_on",
           least: "company_bank_least_cents", through: "company_bank_through_on" }.freeze

  # A balance this old is worth entering again.
  STALE_AFTER = 7.days

  def self.current = new(SystemSetting.where(key: KEYS.values).pluck(:key, :value).to_h)

  # Saves what was given; a blank one is cleared. A balance is dated the day
  # it's entered. keep_balance leaves it and its day alone, for a save that
  # only changes something else, so an old one never passes for today's.
  def self.save!(balance_cents:, least_cents:, through_on:, keep_balance: false, today: Date.current)
    SystemSetting.transaction do
      unless keep_balance
        write(:balance, balance_cents)
        write(:entered_on, balance_cents && today.iso8601)
      end
      write(:least, least_cents)
      write(:through, through_on&.iso8601)
    end
  end

  def self.write(name, value)
    return SystemSetting.where(key: KEYS.fetch(name)).destroy_all if value.nil?

    SystemSetting.set(KEYS.fetch(name), value.to_s)
  end
  private_class_method :write

  def initialize(values) = @values = values

  def balance_cents = integer(:balance)
  def least_cents = integer(:least)
  def entered_on = day(:entered_on)
  def through_on = day(:through)
  def stale?(today = Date.current) = entered_on.present? && entered_on < today - STALE_AFTER

  # Entered before today: the form asks for a new one, and blank keeps this.
  def earlier?(today = Date.current) = entered_on.present? && entered_on < today

  private

  def integer(name) = @values[KEYS.fetch(name)].presence&.to_i
  def day(name) = @values[KEYS.fetch(name)].presence&.then { |value| Date.iso8601(value) }
end
