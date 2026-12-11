# frozen_string_literal: true

# Words for the Contracts page's list and timeline (Tim, 2026-12-11): a
# contract is read by the dates it has things on (ContractDates), never by
# its start and end. Dates in full words.
module ContractsBookHelper
  # "Today, 6:00 PM", "Saturday, December 12", "Friday, January 15, 2027".
  def contract_next_date_words(entry)
    at = entry.at.in_time_zone
    return "Today, #{contract_time_words(at)}" if at.to_date == Date.current

    contract_day_words(at.to_date)
  end

  # "December 19", "May 28, 2027".
  def contract_short_date_words(date)
    date.year == Date.current.year ? date.strftime("%B %-d") : date.strftime("%B %-d, %Y")
  end

  # "Saturday, December 12", with the year when it isn't this year.
  def contract_day_words(date)
    date.year == Date.current.year ? date.strftime("%A, %B %-d") : date.strftime("%A, %B %-d, %Y")
  end

  # A month's dates on one line: "February 1, 5, and 19".
  def contract_month_dates_words(entries, month)
    days = entries.map(&:date).select { |d| d.beginning_of_month == month }.uniq.map(&:day)
    return "" if days.empty?

    "#{month.strftime('%B')} #{days.map(&:to_s).to_sentence}"
  end

  # A timeline dot's tooltip: "Saturday, December 13 · 8:00 PM · Show · Mainstage".
  def contract_dot_words(entry)
    at = entry.at.in_time_zone
    [ contract_day_words(at.to_date), contract_time_words(at), ContractDates.label(entry.event_type), entry.room.presence ].compact.join(" · ")
  end

  def contract_time_words(at)
    at.strftime("%-l:%M %p")
  end
end
