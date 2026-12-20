# frozen_string_literal: true

module MyHelper
  # What an audition decided about them, in one line for My Auditions. Only
  # for a decision Notify has told them of (AuditionDecision#notified_at);
  # talent pools aren't named, since their names are the team's own.
  def audition_decision_words(decision)
    return "Not this time. Thank you for auditioning." if decision.not_this_time?

    casts = decision.audition_decision_casts.sort_by { |c| c.show.date_and_time }
    return "You were chosen." if casts.empty?

    dates = casts.map { |c| "#{c.show.date_and_time.strftime('%A, %B %-d')} as #{c.role.name}" }
    "You were cast: #{dates.to_sentence}."
  end

  # Payee-facing "Paid May 15, 2026 with Zelle" phrasing. Only the hand-payment
  # methods a payee would recognize get named — always "with", never "via".
  # CocoScout-rail deposits, "other", and anything unknown just say the date:
  # naming the platform (or a vague "other") adds nothing for the reader.
  PAID_WITH_LABELS = {
    "cash"  => "with cash",
    "check" => "with check",
    "zelle" => "with Zelle",
    "venmo" => "with Venmo"
  }.freeze

  # Where a payment we sent stands, in the payee's words (Tim, 2026-10-15):
  # on its way until the payout provider says deposited, and "sent" (never
  # "paid") when it never says. stage: PayoutBatchItem#deposit_stage.
  def deposit_stage_phrase(stage, paid_at:, expected_on: nil, deposited_on: nil)
    case stage
    when :deposited then "Deposited #{deposited_on.strftime('%a, %b %-d')}"
    when :on_its_way then expected_on ? "On its way · expected about #{expected_on.strftime('%a, %b %-d')}" : "On its way"
    else "Sent #{paid_at.strftime('%a, %b %-d')}"
    end
  end

  DEPOSIT_STAGE_BADGES = {
    on_its_way: [ "On its way", "bg-blue-50 text-blue-800" ],
    deposited: [ "Deposited", "bg-green-50 text-green-800" ],
    sent: [ "Sent", "bg-gray-100 text-gray-700" ]
  }.freeze

  def deposit_stage_badge(stage)
    label, classes = DEPOSIT_STAGE_BADGES.fetch(stage || :sent)
    tag.span(label, class: "inline-flex items-center rounded-md px-2 py-0.5 text-xs font-medium flex-shrink-0 #{classes}")
  end

  def paid_with_phrase(paid_at, method)
    phrase = +"Paid"
    phrase << " #{paid_at.strftime('%b %-d, %Y')}" if paid_at
    suffix = PAID_WITH_LABELS[method.to_s]
    suffix ? "#{phrase} #{suffix}" : phrase
  end

  # "When was this work?" for a payment line: a single Time/Date, or a
  # [oldest, newest] pair (a pay-run line covering a stretch of days). A pair
  # collapsing to one day reads as that day; the year is only said once when
  # both ends share it.
  def work_dates_text(value)
    return nil if value.blank?
    return value.strftime("%B %-d, %Y") unless value.is_a?(Array)

    min, max = value
    return nil unless min && max

    min = min.to_date
    max = max.to_date
    return min.strftime("%B %-d, %Y") if min == max

    first = min.year == max.year ? min.strftime("%b %-d") : min.strftime("%b %-d, %Y")
    "#{first} – #{max.strftime('%b %-d, %Y')}"
  end
end
