# frozen_string_literal: true

# A contract's money in the words of the side it was written with: the
# contractor reading their own contract, or someone on the contract reading
# it in the contractor's name. Every payment's description is written from
# the organization's side ("Dec 27 — 50% to them", "50% to us"), and what is
# taken out of a payment sits in rows of its own, so a line here says the
# whole of it (Tim, 2026-12-05: "50% to you minus $50 for Booth Tech"):
#
#   50% to you ($80), minus $50 for Booth Tech               $30.00
#   Ticket revenue for the week of Aug 16, minus the $750 fee
#     and $1,050 for Rehearsal                               To be worked out
#
# One place for the contract's page, its row on the Contracts list, and the
# deal in a line. It reads what Contract#payment_schedule_groups already
# works out for the organization's side, so the two sides never disagree
# about which payment a charge comes out of.
class ContractorPaymentLines
  # One payment. charges: what's taken out of it (paying them) or folded
  # into it (paid by them). net: what moves once the charges are out, nil
  # while the amount waits on ticket sales. stage: ContractPayment::PayeeStage
  # for money paid to them; settled: where a payment of theirs stands.
  # note: what the organization wrote about that date's own terms, or what
  # one of a deal's few payments is a share of.
  Line = Data.define(:payment, :words, :amount_words, :net, :stage, :settled, :charges, :note)
  Charge = Data.define(:name, :amount)

  # The dash the app writes between a name and its date ("Booth Tech — Dec
  # 16, 2026"). A hyphen someone typed ("May 08 - May 13, 2026") is theirs.
  DASH = /\s+—\s+/

  attr_reader :contract, :who

  # who: "you" for the contractor; their name for anyone else on the contract.
  def initialize(contract, who: "you")
    @contract = contract
    @who = who
  end

  # "$50" and "$62.50": money inside a sentence.
  def self.plain_money(value)
    amount = value.to_s.delete("$,").to_f
    ActiveSupport::NumberHelper.number_to_currency(amount, precision: (amount % 1).zero? ? 0 : 2)
  end

  # "Jan 6", or "Jan 6, 2027" for a date in another year than this one.
  def self.day_words(date)
    date&.strftime(date.year == Date.current.year ? "%b %-d" : "%b %-d, %Y")
  end

  # What the contract pays them, newest first.
  def paid_to
    @paid_to ||= groups.select { |group| group[:payment].direction_outgoing? }
                       .map { |group| outgoing_line(group) }
                       .sort_by { |line| line.payment.due_date || Date.current }.reverse
  end

  # What they pay the organization, soonest first. A charge taken out of a
  # payment is here too, saying which payment.
  def paid_by
    @paid_by ||= begin
      hosts = groups.each_with_object({}) { |group, found| group[:deductions].each { |charge| found[charge.id] = group[:payment] } }
      payments.select(&:direction_incoming?).sort_by { |payment| payment.due_date || Date.current }
              .map { |payment| incoming_line(payment, hosts[payment.id]) }
    end
  end

  def paid_total = paid_to.select { |line| line.stage.paid? }.sum { |line| line.net.to_f }.round(2)
  def on_its_way_total = paid_to.select { |line| line.stage.on_its_way? }.sum { |line| line.net.to_f }.round(2)
  def coming = paid_to.reject { |line| line.stage.paid? || line.stage.on_its_way? }
  def coming_total = coming.sum { |line| line.net.to_f }.round(2)
  # Every payment still to come waits on ticket sales: there is no figure to show.
  def coming_unknown? = coming.any? && coming.all? { |line| line.net.nil? }

  # What they owe that isn't taken out of a payment: already due, and later.
  def owed_now = owed.select { |payment| payment.due_date.nil? || payment.due_date <= Date.current }.sum { |payment| payment.amount.to_f }
  def owed_later = owed.sum { |payment| payment.amount.to_f } - owed_now

  # The deal in one line, charges included: "Revenue share: 50% to you, 50%
  # to Stars & Garters, minus Booth Tech at $25 per hour". Nil for a deal
  # written by hand.
  def deal_words
    base = deal_base
    taken, billed = recurring_charges.partition { |charge| charge[:taken_out] }
    list = ->(charges) { charges.map { |charge| charge[:words] }.to_sentence(two_words_connector: " and ", last_word_connector: ", and ") }
    # A deal with no fee of its own is only its charges.
    return (taken + billed).any? ? "#{list.(taken + billed)} #{(taken + billed).one? ? 'is' : 'are'} billed to #{who}" : nil unless base

    base += (base.include?(", minus ") ? " and " : ", minus ") + list.(taken) if taken.any?
    # What they pay comes before how it is paid: a deal paid in a few
    # payments has its rehearsals in the same payments.
    if billed.any? && pays_organization?
      "#{base}, plus #{list.(billed)}#{deal_timing}"
    elsif billed.any?
      "#{base}#{deal_timing}. #{list.(billed)} #{billed.one? ? 'is' : 'are'} billed to #{who} as well"
    else
      "#{base}#{deal_timing}"
    end
  end

  private

  def organization_name = contract.organization&.name.presence || "the organization"
  def you? = who == "you"
  def subject = you? ? "You" : who

  def payments
    @payments ||= contract.contract_payments.to_a.reject(&:status_cancelled?)
  end

  def groups
    @groups ||= contract.payment_schedule_groups(payments.sort_by { |payment| payment.due_date || Date.current })
  end

  # Not a charge that rides a payment: something they pay themselves.
  def owed
    payments.select { |payment| payment.direction_incoming? && payment.status_pending? && !payment.deduct_from_payout? && !payment.nothing_to_collect? }
  end

  def outgoing_line(group)
    payment = group[:payment]
    charges = charges_by_name(group[:deductions])
    taken = charges.sum(&:amount)
    known = !payment.awaiting_amount?
    words = base_words(payment)
    if charges.any?
      list = money_for(charges)
      # A line that already takes a fee out says "and" for the rest; any
      # other says what the share came to before the charges.
      if words.include?(", minus ")
        words = "#{words} and #{list}"
      else
        words = "#{words} (#{self.class.plain_money(payment.amount)})" if known && !words.include?("(")
        words = "#{words}, minus #{list}"
      end
      # The charges came to more than the payment: the rest doesn't vanish.
      words = "#{words}. #{self.class.plain_money(taken - payment.amount.to_f)} of that is still owed" if known && payment.status_pending? && taken > payment.amount.to_f + 0.004
    end
    net = known ? [ payment.amount.to_f - taken, 0 ].max.round(2) : nil
    amount_words = known ? money(net) : (contract.guarantee_amount_label(payment) || "To be worked out")
    Line.new(payment:, words:, amount_words:, net:, stage: payment.payee_stage, settled: nil, charges:, note: note_for(payment))
  end

  def incoming_line(payment, host)
    folded = folded_charges(payment)
    words = base_words(payment)
    words = "#{words}, including #{money_for(folded)}" if folded.any?
    Line.new(payment:, words:, amount_words: money(payment.amount), net: payment.amount.to_f, stage: nil,
             settled: settled_words(payment, host), charges: folded, note: note_for(payment))
  end

  # Where a payment of theirs stands. One that rides a payment names it.
  def settled_words(payment, host)
    day = ->(date) { self.class.day_words(date) }
    of_host = host&.due_date ? "the #{day.(host.due_date)} payment" : "a payment"
    if payment.status_paid?
      next_words = payment.received_via_label
      if payment.payment_method == "payout_deduction" then "Taken out of #{of_host}"
      elsif next_words.nil? || next_words.start_with?("Paid", "Set to") then next_words || "Paid"
      elsif next_words == "Another way" then "Paid another way"
      else "Paid by #{next_words.match?(/\A[A-Z][a-z]+\z/) && !next_words.in?(%w[Zelle Venmo]) ? next_words.downcase : next_words}"
      end
    elsif payment.deduct_from_payout?
      "Comes out of #{of_host}"
    else
      payment.due_date ? "Due #{day.(payment.due_date)}" : "Scheduled"
    end
  end

  # The payment's own description, turned to face them, without the date its
  # row already shows.
  def base_words(payment)
    words = payment.description.to_s.strip
    if (date = payment.due_date)
      day = Regexp.escape(date.strftime("%b %-d"))
      words = words.sub(/\A#{day}#{DASH}/, "").sub(/#{DASH}#{day}(, \d{4})?\z/, "")
    end
    # "Ticket revenue less $750.00 fee — week of Aug 16"
    if (fee = words.match(/\ATicket revenue (?:less|minus) (\$[\d,.]+) fee(?:#{DASH}(.+))?\z/))
      stretch = fee[2].to_s
      of = stretch.empty? ? "" : (stretch.start_with?("week of") ? " for the #{stretch}" : " for #{stretch}")
      return "Ticket revenue#{of}, minus the #{self.class.plain_money(fee[1])} fee"
    end
    words = words.gsub(/\bto them\b/, "to #{who}").gsub(/\bto (?:us|venue)\b/, "to #{organization_name}")
    words.presence || "Payment"
  end

  # Charges with one name, added up: nine rehearsals are one figure, and the
  # rows under "what you pay" list each.
  def charges_by_name(deductions)
    deductions.group_by { |charge| charge.billed_description.to_s.split(DASH, 2).first.presence || "Charge" }
              .map { |name, rows| Charge.new(name:, amount: rows.sum { |row| row.amount.to_f }.round(2)) }
  end

  # What's folded into a payment of theirs, by name and by the date it was
  # for when that isn't the payment's own.
  def folded_charges(payment)
    parts = (payment.service_components + payment.merged_components).map do |part|
      name, tail = part["name"].to_s.split(DASH, 2)
      date = (Date.parse(part["billed_for"].to_s) rescue nil) || (Date.parse(tail.to_s) rescue nil)
      date = nil if date == payment.due_date
      [ [ name.presence || "Charge", date ], part["amount"].to_f ]
    end
    parts.group_by(&:first).map do |(name, date), rows|
      Charge.new(name: date ? "#{name} on #{date.strftime('%b %-d')}" : name, amount: rows.sum(&:last).round(2))
    end
  end

  # "$50 for Booth Tech and $100 for Rehearsal"
  def money_for(charges)
    charges.map { |charge| "#{self.class.plain_money(charge.amount)} for #{charge.name}" }
           .to_sentence(two_words_connector: " and ", last_word_connector: ", and ")
  end

  def money(value) = ActiveSupport::NumberHelper.number_to_currency(value)

  # A date with terms of its own can carry the organization's note about
  # them ("Your contract includes 2 hours of free rehearsal").
  # One of a deal's few payments says what it is a share of, as the plan
  # wrote it: "50% of the $4,350.00 for 13 events and 9 rehearsals."
  def note_for(payment)
    return payment.notes.presence if payment.plan_part?

    payment.show_id ? contract.terms_for(payment.show)["note"].presence : nil
  end

  def deal_base
    cfg = contract.draft_payment_config
    keep = you? ? "keep" : "keeps"
    pay = you? ? "pay" : "pays"
    case contract.draft_payment_structure
    when "flat_fee"
      return nil unless cfg["flat_fee_amount"].to_s.delete("$,").to_f.positive?

      fee = self.class.plain_money(cfg["flat_fee_amount"])
      per = contract.flat_fee_basis == "per_show" ? " per show" : ""
      case cfg["flat_fee_direction"]
      when "ticket_revenue_minus_fee" then "#{subject} #{keep} the ticket revenue#{settled_by}, minus a #{fee} fee#{per}"
      when "outgoing" then "#{organization_name} pays #{who} a flat fee of #{fee}#{per}"
      else "#{subject} #{pay} #{organization_name} a flat fee of #{fee}#{per}"
      end
    when "per_event"
      return nil unless cfg["per_event_amount"].to_s.delete("$,").to_f.positive?

      amount = self.class.plain_money(cfg["per_event_amount"])
      cfg["per_event_direction"] == "outgoing" ? "#{organization_name} pays #{who} #{amount} per event" : "#{subject} #{pay} #{organization_name} #{amount} per event"
    when "revenue_share"
      ours = cfg["revenue_our_share"].presence || 50
      theirs = cfg["revenue_their_share"].presence || (100 - ours.to_i)
      least = contract.guarantee_short_words
      "Revenue share: #{theirs}% to #{who}#{" (#{least})" if least}, #{ours}% to #{organization_name}#{settled_by}"
    end
  end

  # How a per-event deal is paid: event by event, all upfront, or in a few
  # payments on set dates (ContractPaymentPlan): ", in 2 payments: 50% by
  # Jan 6, 2027 and 50% by Aug 6, 2027".
  def deal_timing
    return "" unless contract.draft_payment_structure == "per_event" && deal_base

    case contract.draft_payment_config["per_event_timing"]
    when "upfront" then ", paid upfront"
    when ContractPaymentPlan::PLAN_TIMING then ", #{contract.payment_plan_words&.sub(/\AIn/, 'in') || 'in a few payments'}"
    else ", paid event by event"
    end
  end

  # Ticket money settled by the week or the month says so; night by night
  # is what anyone expects.
  def settled_by
    case contract.settlement_cadence
    when "weekly" then ", settled each week"
    when "monthly" then ", settled each month"
    else ""
    end
  end

  # The deal has them paying the organization, so a charge is one more thing they pay.
  def pays_organization?
    cfg = contract.draft_payment_config
    (contract.draft_payment_structure == "flat_fee" && !cfg["flat_fee_direction"].in?(%w[outgoing ticket_revenue_minus_fee])) ||
      (contract.draft_payment_structure == "per_event" && cfg["per_event_direction"] != "outgoing")
  end

  # What the contract charges them again and again: its services and its
  # rates for rehearsals and the like, each with its price.
  def recurring_charges
    nets = contract.can_net_services_from_payout?
    services = contract.draft_services.select { |service| (service["direction"].presence || "incoming") == "incoming" && service["unit_price"].to_f.positive? }.map do |service|
      rate = if service["unit"] == "hourly" then "per hour"
      elsif service["per_event"] then "per date"
      end
      { words: [ "#{service['name']} at #{self.class.plain_money(service['unit_price'])}", rate ].compact.join(" "),
        taken_out: nets && service["settlement"] == "payout_deduction" }
    end
    rates = contract.draft_event_rates.select { |rate| (rate["direction"].presence || "incoming") == "incoming" && rate["amount"].to_f.positive? }.map do |rate|
      name = EventTypes.labels[rate["event_type"]] || rate["event_type"].to_s.titleize
      { words: "#{name} at #{self.class.plain_money(rate['amount'])} #{rate['unit'] == 'hourly' ? 'per hour' : 'per date'}",
        taken_out: nets && rate["settlement"] == "payout_deduction" }
    end
    (services + rates).uniq { |charge| charge[:words] }
  end
end
