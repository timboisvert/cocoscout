# frozen_string_literal: true

# Superadmin → Profiles (Tim, 2026-12-18: "I wanna know who's using the
# feature"): who is changing their profile, how many people do each day, and
# whether profiles are growing. Counted from ProfileEditDay, a day for each
# person who changed their profile. The App Review accounts are left out, as
# everywhere in superadmin.
#
# days: the period the page looks at (the tiles for today, 7 and 30 days stay
# what they say).
class ProfileUsageReport
  PERIODS = [ 30, 90, 365 ].freeze
  EDITORS_SHOWN = 200

  def initialize(today: Date.current, days: 30)
    @today = today
    @days = days.to_i.in?(PERIODS) ? days.to_i : 30
  end

  attr_reader :today, :days

  def from = today - (days - 1)

  # Distinct people who changed their profile in the last n days.
  def editing(n) = edit_days.where(day: (today - (n - 1))..today).distinct.count(:person_id)

  # The same count for the n days before those, to say which way it's going.
  def editing_before(n) = edit_days.where(day: (today - (2 * n - 1))..(today - n)).distinct.count(:person_id)

  # People who changed their profile each day of the period: { "2026-12-18" => 4, ... }
  def editing_by_day
    counts = edit_days.where(day: from..today).group(:day).distinct.count(:person_id)
    (from..today).to_h { |day| [ day.iso8601, counts[day].to_i ] }
  end

  # Profiles created each day of the period.
  def new_by_day
    counts = people.where(created_at: from.beginning_of_day..today.end_of_day).pluck(:created_at).map { |at| at.to_date }.tally
    (from..today).to_h { |day| [ day.iso8601, counts[day].to_i ] }
  end

  def new_in_period = new_by_day.values.sum

  def new_before = people.where(created_at: (from - days).beginning_of_day..(from - 1).end_of_day).count

  # Every profile there was at the end of each day of the period.
  def total_by_day
    running = people.where(created_at: ...from.beginning_of_day).count
    new_by_day.transform_values { |added| running += added }
  end

  def total = people.count

  # Everyone who has ever changed their profile (as far back as the days go).
  def ever_edited = edit_days.distinct.count(:person_id)

  # The parts of a profile people changed in the period, most people first: [[name, people], ...]
  def sections
    counts = Hash.new { |hash, key| hash[key] = Set.new }
    edit_days.where(day: from..today).pluck(:person_id, :sections).each do |person_id, keys|
      keys.each { |key| counts[key] << person_id }
    end
    counts.filter_map { |key, ids| [ ProfileEditDay::SECTIONS[key], ids.size ] if ProfileEditDay::SECTIONS[key] }.sort_by { |name, n| [ -n, name ] }
  end

  # Who changed their profile in the period, the latest first:
  # [{ person:, last_day:, days:, sections: [names] }, ...]
  def editors
    @editors ||= begin
      rows = edit_days.where(day: from..today).pluck(:person_id, :day, :sections).group_by(&:first)
      found = Person.where(id: rows.keys).index_by(&:id)
      rows.filter_map do |person_id, list|
        next unless found[person_id]

        keys = list.flat_map(&:last).uniq
        { person: found[person_id], last_day: list.map { |row| row[1] }.max, days: list.size,
          sections: ProfileEditDay::SECTIONS.select { |key, _| keys.include?(key) }.values }
      end.sort_by { |row| [ -row[:last_day].jd, -row[:days], row[:person].name.to_s ] }
    end
  end

  # Whether any day of the period is one filled in from what people had added.
  def filled_in_days? = from < ProfileEditDay::RECORDED_FROM

  private

  def people = Person.where.not("people.email LIKE ?", "%@#{SuperadminController::DEMO_EMAIL_DOMAIN}")

  def edit_days = ProfileEditDay.joins(:person).merge(people)
end
