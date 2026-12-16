# frozen_string_literal: true

module SuperadminFinancesHelper
  # Cents as dollars, e.g. -$12.50.
  def usd(cents)
    cents.nil? ? "—" : number_to_currency(cents.to_i / 100.0)
  end

  # An org's plan in a few words: what it pays CocoScout for.
  def plan_words(org)
    plan = if org.comped_indefinitely? then "Plan comped"
    elsif org.comped? then [ "Plan comped until #{org.comped_until.strftime('%b %-d')}", plan_after_comp(org) ].compact.join(", then ")
    elsif org.pro_on_monthly_bill? then org.pro_monthly_until ? "Pro, monthly, ends #{org.pro_monthly_until.strftime('%b %-d')}" : "Pro, monthly"
    elsif org.subscription_status == "past_due" then "Pro, past due"
    elsif org.subscription_status.in?(SubscriptionSyncService::ACCESS_STATUSES) then org.subscription_interval == "year" ? "Pro, yearly" : "Pro, monthly"
    else "Free"
    end
    return plan unless org.on_paid_plan?

    "#{plan} · #{org.comped_usage? ? 'usage comped' : 'usage billed'}"
  end

  # The paid plan that takes over when a comp ends, nil when none does: they
  # kept Pro while the comp still had days left, so the first payment waits for
  # its end (Tim, 2026-12-16: one of our first customers started paying, and
  # the page still said only "Plan comped until Dec 30").
  def plan_after_comp(org)
    return if org.comped_indefinitely? || org.comped_until.blank?
    return "Pro, monthly" if org.pro_on_monthly_bill?(org.comped_until + 1.second)
    return if org.subscription_canceled_at.present?
    return unless org.subscription_status.in?(SubscriptionSyncService::ACCESS_STATUSES)

    org.subscription_interval == "year" ? "Pro, yearly" : "Pro, monthly"
  end

  def plan_tone(org)
    return "bg-red-50 text-red-700 border-red-200" if org.subscription_status == "past_due"
    return "bg-green-50 text-green-700 border-green-200" if org.comped?
    return "bg-pink-50 text-pink-700 border-pink-200" if org.on_paid_plan?

    "bg-gray-50 text-gray-600 border-gray-200"
  end
end
