# frozen_string_literal: true

# A per-event deal paid ahead in a few payments on chosen dates, with the
# rehearsals paid ahead in the same payments (Tim, 2026-12-03: Abyssal Zone
# Collective pays half its charges now and half a week before it starts).
#
# The deal's "When is it paid?" has a third answer beside event by event and
# all upfront. In draft_payment_config:
#
#   "per_event_timing"       => "installments"
#   "per_event_installments" => [{ "percent" => 50.0, "due_date" => "2026-12-05" },
#                                { "percent" => 50.0, "due_date" => "2027-08-02" }]
#
# and a kind of date with its own rate (a rehearsal) can be paid in the same
# payments instead of on its own date: event_rates[n]["settlement"] => "prepaid".
#
# What the payments split is everything the deal charges for its dates: each
# event at its own fee, plus every paid-ahead rehearsal. Each payment is its
# percent of that; the last takes the rest, so they always add up.
#
# Before signing the payments are worked out from the draft's dates
# (#draft_plan_payments, read by #billed_draft_payments). Once signed they
# are ContractPayment rows marked with a "plan" component, and
# #settle_payment_plan! keeps them true to the dates as they stand: a date
# added, removed or re-priced changes what is still owed, never what was paid.
module ContractPaymentPlan
  extend ActiveSupport::Concern

  PLAN_TIMING = "installments"
  PREPAID = "prepaid"

  class_methods do
    # The form's rows as stored parts, earliest first: a date each, and
    # percents that add up to 100 (the last takes whatever is left).
    def normalize_plan_parts(rows)
      rows = rows.values if rows.respond_to?(:values) && !rows.is_a?(Array)
      parts = Array(rows).filter_map do |row|
        row = row.to_unsafe_h if row.respond_to?(:to_unsafe_h)
        next unless row.respond_to?(:to_h)

        row = row.to_h.stringify_keys
        due = (Date.iso8601(row["due_date"].to_s) rescue nil)
        next unless due

        { "percent" => row["percent"].to_s.delete("%").to_f, "due_date" => due.iso8601 }
      end
      parts = parts.each_with_index.sort_by { |part, i| [ part["due_date"], i ] }.map(&:first)

      left = 100.0
      parts.each_with_index.filter_map do |part, i|
        percent = i == parts.size - 1 ? left : part["percent"].clamp(0.0, left)
        left = (left - percent).round(4)
        part.merge("percent" => percent.round(2)) if percent.positive?
      end
    end
  end

  # The dates and percents of the payments, [] when the deal isn't paid this way.
  def payment_plan_parts
    return [] unless per_event_deal? && draft_payment_config["per_event_timing"] == PLAN_TIMING

    self.class.normalize_plan_parts(draft_payment_config["per_event_installments"])
  end

  def payment_plan?
    payment_plan_parts.any?
  end

  # Which way a per-event deal's money goes.
  def per_event_direction
    draft_payment_config["per_event_direction"] == "outgoing" ? "outgoing" : "incoming"
  end

  # A rate whose dates are paid in the plan's payments. Only money they owe
  # us, on a deal where the events are money they owe us too; anywhere else
  # "prepaid" is billed on each date, as "direct" is.
  def rate_prepaid?(rate)
    rate["settlement"] == PREPAID && (rate["direction"].presence || "incoming") == "incoming" &&
      per_event_direction == "incoming" && payment_plan?
  end

  # Whether a date of this kind, with these terms of its own, is paid for in
  # the plan's payments: an event of the deal, or a kind that's paid ahead.
  # Not a date priced at $0, which costs nothing anywhere.
  def plan_covers_date?(event_type, terms)
    return false unless payment_plan?

    rate = event_rate_for_type(event_type)
    return false if rate && !rate_prepaid?(rate)

    terms = Hash(terms)
    own = rate && rate["unit"] == "hourly" && terms.key?("total") ? terms["total"] : terms["amount"]
    own.nil? || own.to_f.positive?
  end

  PLAN_DATE_WORDS = "Paid for in the contract's payments, not on this date."

  # The deal's fee for one date, after the volume discount.
  def per_event_fee
    fee = draft_payment_config["per_event_amount"].to_f
    percent = draft_payment_config["per_event_discount_percent"].to_f
    if draft_payment_config["per_event_has_discount"].to_s == "true" && percent.positive? && percent <= 100
      fee *= (1 - (percent / 100.0))
    end
    fee
  end

  # --- Before signing -----------------------------------------------------

  # What the plan covers on a draft: { total:, counts: { "event" => 13, "rehearsal" => 9 } }
  def draft_payment_plan
    counts = Hash.new(0)
    events = draft_bookings.sum do |booking|
      type = booking["event_type"].presence || default_event_type
      next 0 if event_rate_for_type(type)

      terms = date_terms_for_booking(booking["starts_at"])
      amount = terms.key?("amount") ? terms["amount"].to_f : per_event_fee
      counts["event"] += 1 if amount.positive?
      amount
    end
    prepaid = draft_prepaid_charges
    prepaid.each { |charge| counts[charge["description"].to_s.split(" — ").first.downcase] += 1 }
    { total: (events + prepaid.sum { |c| c["amount"].to_f }).round(2), counts: counts }
  end

  # The plan's payments, shaped like the deal's draft payments.
  def draft_plan_payments
    parts = payment_plan_parts
    return [] if parts.empty?

    plan = draft_payment_plan
    return [] unless plan[:total].positive?

    split_plan_amount(plan[:total], parts).each_with_index.filter_map do |amount, i|
      next unless amount.positive?

      { "description" => plan_part_name(i + 1, parts.size), "source" => "Per event", "amount" => amount,
        "direction" => per_event_direction, "due_date" => parts[i]["due_date"], "plan_part" => i + 1,
        "notes" => plan_part_notes(parts[i]["percent"], plan) }
    end
  end

  # The deal's draft payments with the plan's in place of the per-date ones.
  # By-hand extras stay.
  def apply_payment_plan_to_draft_payments(payments)
    return payments unless payment_plan?

    draft_plan_payments + Array(payments).select { |p| p["extra"] }
  end

  # --- Once signed --------------------------------------------------------

  # What the plan covers now, from the dates as they stand. A date already
  # settled on its own (paid event by event before the deal changed to this)
  # is left out: its money has moved.
  def live_payment_plan
    settled = contract_payments.reject(&:plan_part?).select { |p| p.status_paid? || p.in_payout_run? || p.carried_balance? }
    settled_show_ids = settled.reject { |p| service_charge?(p) }.filter_map(&:show_id).to_set
    billed = settled.map(&:billed_description).to_set
    rated = separately_rated_event_types
    counts = Hash.new(0)

    events = contract_shows.where(canceled: false).to_a.sum do |show|
      next 0 if rated.include?(show.event_type) || settled_show_ids.include?(show.id)

      terms = terms_for(show)
      amount = terms.key?("amount") ? terms["amount"].to_f : per_event_fee
      counts["event"] += 1 if amount.positive?
      amount
    end

    rehearsals = event_rate_service_lines(prepaid: true).sum do |line|
      Array(line["events"]).sum do |event|
        starts_at = (Time.zone.parse(event["starts_at"].to_s) rescue nil)
        next 0 unless starts_at
        next 0 if billed.include?("#{line['name']} — #{starts_at.strftime('%b %-d, %Y')}")

        price = (event["unit_price"] || line["unit_price"]).to_f
        amount = line["unit"] == "hourly" ? (event["hours"].to_f * price).round(2) : price.round(2)
        counts[line["name"].to_s.downcase] += 1 if amount.positive?
        amount
      end
    end

    { total: (events + rehearsals).round(2), counts: counts }
  end

  # Make the plan's payment rows match the deal and the dates as they stand.
  #
  # A payment that's paid, on a payout run, being paid right now, or changed
  # by hand is fixed: it keeps its amount. What's left of the total is split
  # across the payments still open, by their percents. With every payment
  # fixed and money still owed (a date added after the last one was paid),
  # the rest is one more payment, "Balance". A deal that no longer pays this
  # way drops the open ones.
  def settle_payment_plan!
    contract_payments.reset
    rows = contract_payments.select { |p| p.plan_part? && !p.status_cancelled? }
    fixed, open = rows.partition do |p|
      !p.status_pending? || p.in_payout_run? || p.amount_changed_at.present? || p.stripe_checkout_session_id.present?
    end

    parts = payment_plan_parts
    if parts.empty?
      open.each(&:destroy!)
      return
    end

    plan = live_payment_plan
    remaining = (plan[:total] - fixed.sum { |p| p.amount.to_f }).round(2)
    fixed_parts = fixed.map(&:plan_part).to_set
    targets = parts.each_with_index.filter_map { |part, i| part.merge("part" => i + 1) unless fixed_parts.include?(i + 1) }
    if targets.empty? && remaining.positive?
      balance = open.find { |p| p.plan_part.to_i > parts.size }
      targets = [ { "part" => balance&.plan_part || ([ parts.size ] + fixed_parts.to_a).max + 1, "percent" => 100.0,
                    "due_date" => (balance&.due_date || Date.current).iso8601, "balance" => true } ]
    end

    amounts = remaining.positive? ? split_plan_amount(remaining, targets) : targets.map { 0.0 }
    kept = targets.zip(amounts).filter_map do |target, amount|
      next unless amount.positive?

      attrs = {
        description: target["balance"] ? "Balance" : plan_part_name(target["part"], parts.size),
        amount: amount, amount_tbd: false, direction: per_event_direction,
        due_date: Date.iso8601(target["due_date"]),
        notes: target["balance"] ? "What the dates added since the payments were made come to." : plan_part_notes(target["percent"], plan)
      }
      row = open.find { |p| p.plan_part == target["part"] }
      if row
        row.update!(attrs)
        row
      else
        contract_payments.create!(attrs.merge(components: [ { "kind" => "plan", "part" => target["part"] } ]))
      end
    end
    (open - kept).each(&:destroy!)
    contract_payments.reset
  end

  # One sentence for the signed document about each kind of date paid ahead:
  # "Rehearsal charges ($450.00 in all) are paid ahead, in the payments below."
  def draft_prepaid_sentences
    return [] unless status_draft?

    draft_prepaid_charges.group_by { |c| c["description"].to_s.split(" — ").first }.map do |name, charges|
      total = ActiveSupport::NumberHelper.number_to_currency(charges.sum { |c| c["amount"].to_f })
      "#{name} charges (#{total} in all) are paid ahead, in the payments below."
    end
  end

  # "In 2 payments: 50% by Dec 5, 2026, and 50% by Aug 2, 2027"
  def payment_plan_words
    parts = payment_plan_parts
    return nil if parts.empty?

    each = parts.map { |part| "#{number_for(part['percent'])}% by #{Date.iso8601(part['due_date']).strftime('%b %-d, %Y')}" }
    "In #{parts.size} #{'payment'.pluralize(parts.size)}: #{each.to_sentence}"
  end

  private

  # `total` split by the parts' percents (taken as weights, so parts that
  # don't add up to 100 still share all of it); the last takes the rest.
  def split_plan_amount(total, parts)
    weight = parts.sum { |part| part["percent"].to_f }
    return parts.map { 0.0 } unless weight.positive?

    amounts = parts.map { |part| (total * part["percent"].to_f / weight).round(2) }
    amounts[-1] = (total - amounts[0...-1].sum).round(2)
    amounts
  end

  def plan_part_name(part, of)
    of == 1 ? "Payment" : "Payment #{part} of #{of}"
  end

  # "50% of the $4,000.00 for 13 events and 9 rehearsals."
  def plan_part_notes(percent, plan)
    covers = plan[:counts].map { |name, count| "#{count} #{name.pluralize(count)}" }.to_sentence
    total = ActiveSupport::NumberHelper.number_to_currency(plan[:total])
    "#{number_for(percent)}% of the #{total} for #{covers.presence || 'the dates'}."
  end
end
