# frozen_string_literal: true

# The days banks in the United States are closed besides weekends, so
# nothing moves between Stripe and a bank: the Federal Reserve's holidays.
# One that falls on a Sunday is kept on the Monday; one on a Saturday isn't
# moved.
module BankHolidays
  def self.include?(date)
    on(date.year).include?(date)
  end

  # A day money moves.
  def self.open?(date) = !date.saturday? && !date.sunday? && !include?(date)

  def self.on(year)
    @on ||= {}
    @on[year] ||= begin
      nth = ->(month, wday, count) { first = Date.new(year, month, 1); first + ((wday - first.wday) % 7) + ((count - 1) * 7) }
      last_monday_of_may = Date.new(year, 5, 31).then { |last| last - ((last.wday - 1) % 7) }
      [ Date.new(year, 1, 1), nth[1, 1, 3], nth[2, 1, 3], last_monday_of_may, Date.new(year, 6, 19), Date.new(year, 7, 4), nth[9, 1, 1],
        nth[10, 1, 2], Date.new(year, 11, 11), nth[11, 4, 4], Date.new(year, 12, 25) ].map { |day| day.sunday? ? day + 1 : day }
    end
  end
end
