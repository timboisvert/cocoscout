# frozen_string_literal: true

# One period a sales tax return covers: a month, a quarter, or a year,
# by how often the organization files (SalesTaxSchedule#frequency; a tax
# with nothing entered goes by the month). Its key is what the address
# carries: "2026-10", "2026-Q4", "2026".
SalesTaxPeriod = Data.define(:from, :to) do
  def self.containing(date, frequency = "monthly")
    date = date.to_date
    case frequency
    when "quarterly" then new(from: date.beginning_of_quarter, to: date.end_of_quarter)
    when "annual" then new(from: date.beginning_of_year, to: date.end_of_year)
    else new(from: date.beginning_of_month, to: date.end_of_month)
    end
  end

  # The period a key names, for a tax filed this often; nil when the key
  # isn't one of that tax's periods.
  def self.parse(key, frequency = "monthly")
    key = key.to_s
    start = case frequency
    when "quarterly" then (m = key.match(/\A(\d{4})-Q([1-4])\z/)) && Date.new(m[1].to_i, ((m[2].to_i - 1) * 3) + 1, 1)
    when "annual" then (m = key.match(/\A(\d{4})\z/)) && Date.new(m[1].to_i, 1, 1)
    else (m = key.match(/\A(\d{4})-(0[1-9]|1[0-2])\z/)) && Date.new(m[1].to_i, m[2].to_i, 1)
    end
    start ? containing(start, frequency) : nil
  end

  def key
    if year? then from.year.to_s
    elsif quarter? then "#{from.year}-Q#{((from.month - 1) / 3) + 1}"
    else from.strftime("%Y-%m")
    end
  end

  # "October 2026", "Q4 2026", "2026".
  def label
    if year? then from.year.to_s
    elsif quarter? then "Q#{((from.month - 1) / 3) + 1} #{from.year}"
    else from.strftime("%B %Y")
    end
  end

  def following
    self.class.containing(to + 1, frequency)
  end

  def frequency
    if year? then "annual"
    elsif quarter? then "quarterly"
    else "monthly"
    end
  end

  # The first day of each month in it.
  def months
    list = []
    month = from
    while month <= to
      list << month
      month = month.next_month
    end
    list
  end

  def cover?(date) = (from..to).cover?(date)

  private

  def year? = from == from.beginning_of_year && to == from.end_of_year
  def quarter? = !year? && from == from.beginning_of_quarter && to == from.end_of_quarter
end
