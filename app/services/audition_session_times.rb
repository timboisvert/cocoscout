# frozen_string_literal: true

# Splits a stretch of time into audition sessions (1.5.3): sessions of so
# many hours one after another, the last one shorter if the time runs out.
# No hours: the whole stretch is one session.
module AuditionSessionTimes
  module_function

  def split(starts, ends, hours: nil)
    return [ [ starts, ends ] ] if hours.nil? || hours <= 0

    length = (hours * 3600).round
    times = []
    from = starts
    while from < ends && times.size < 48
      to = [ from + length, ends ].min
      times << [ from, to ]
      from = to
    end
    times
  end
end
