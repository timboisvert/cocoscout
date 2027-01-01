# frozen_string_literal: true

# Words for Memberships → Levels (the 1.7 plan's §7).
module TicketMembershipsHelper
  # "$10" in a sentence, "$12.50" when there are cents.
  def membership_money(cents)
    number_to_currency(cents / 100.0, precision: (cents % 100).zero? ? 0 : 2)
  end

  # "per year", "per 6 months", "per month": beside a level's price.
  def membership_period_words(months)
    case months
    when 12 then "per year"
    when 1 then "per month"
    else "per #{months} months"
    end
  end

  # How a level's members can pay, in a level's row: what the level
  # chooses, within what Ticketing settings → Renewals and monthly payments
  # allows (Ticketing::PaymentPlans decides what its checkout offers).
  def membership_pay_words(level, profile)
    renews = Ticketing::PaymentPlans.renew?(level, profile)
    monthly = Ticketing::PaymentPlans.monthly?(level, profile)
    each_month = "pay #{membership_money(Ticketing::PaymentPlans.monthly_cents(level))} each month" if monthly
    if renews && monthly then "Can renew on their card, or #{each_month}"
    elsif renews then "Can renew on their card"
    elsif monthly then "Can #{each_month}"
    else "Paid in full #{Ticketing::PaymentPlans.each_words(level.period_months)}"
    end
  end
end
