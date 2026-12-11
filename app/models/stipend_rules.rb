# frozen_string_literal: true

# An organization's stipend rules (Staffing settings → Stipends; Tim,
# 2026-12-11): for each choice, the options it offers and which is the
# default. A stipend set up for one person offers only the offered options,
# starting on the default; a choice with one option offered isn't a choice,
# and every stipend follows it. Out of the box every option is offered.
#
# A change here is for stipends set up afterward (Tim, 2026-12-11: "Only new
# ones"); a running stipend keeps its own terms.
#
# Stored on organizations.stipend_rules:
#   { "offered" => { "frequency" => [...], ... },
#     "default" => { "frequency" => "monthly", ... },
#     "monthly_day" => 1, "twice_days" => [1, 15],
#     "times_days" => [1, 8, 15, 22], "weekday" => 5 }
class StipendRules
  OPTIONS = {
    "frequency" => %w[monthly twice_monthly times_monthly biweekly weekly],
    "amount_basis" => %w[month payment],
    "pays_for" => %w[worked ahead],
    "partial" => %w[prorate full],
    "report" => %w[none note hours],
    "approval" => %w[required none]
  }.freeze

  DEFAULTS = {
    "frequency" => "monthly", "amount_basis" => "month", "pays_for" => "worked",
    "partial" => "prorate", "report" => "note", "approval" => "required"
  }.freeze

  TITLES = {
    "frequency" => "How often", "amount_basis" => "The amount entered is",
    "pays_for" => "What each payment pays for", "partial" => "A first or last period that is only part of one",
    "report" => "Reports", "approval" => "Approval"
  }.freeze

  LABELS = {
    "frequency" => { "monthly" => "Every month", "twice_monthly" => "Twice a month",
                     "times_monthly" => "A number of times a month", "biweekly" => "Every two weeks", "weekly" => "Every week" },
    "amount_basis" => { "month" => "For the month", "payment" => "For each payment" },
    "pays_for" => { "worked" => "Work already done", "ahead" => "Paid ahead" },
    "partial" => { "prorate" => "Paid by the days in it", "full" => "Paid in full" },
    "report" => { "none" => "None", "note" => "A short note of what they did", "hours" => "Hours and a note" },
    "approval" => { "required" => "Pay waits until a manager approves the report",
                    "none" => "Paid on pay day; the report is for the record" }
  }.freeze

  # A line under an option, where its words need one.
  HINTS = {
    "amount_basis" => { "month" => "Split evenly across its pay days: $1,000 four times a month is $250 each time.",
                        "payment" => "$1,000 four times a month is $4,000 per month." },
    "pays_for" => { "worked" => "Since the pay day before. January 1 pays for December.",
                    "ahead" => "Until the next pay day. January 1 pays for January." },
    "report" => { "hours" => "The hours are for the record. The pay stays the same." },
    "approval" => { "required" => "Only for work already done: a payment made ahead has no work yet to approve." }
  }.freeze

  PAY_DAY_DEFAULTS = { "monthly_day" => 1, "twice_days" => [ 1, 15 ], "times_days" => [ 1, 8, 15, 22 ], "weekday" => 5 }.freeze

  # The last day of the month, whatever its length.
  LAST_DAY = 31

  attr_reader :organization

  def self.for(organization) = new(organization)

  def initialize(organization)
    @organization = organization
    @data = organization.stipend_rules.is_a?(Hash) ? organization.stipend_rules : {}
  end

  def enabled? = organization.stipends_enabled?

  def offered(choice)
    list = OPTIONS.fetch(choice) & Array(@data.dig("offered", choice))
    list.presence || OPTIONS.fetch(choice)
  end

  def offered?(choice, option) = offered(choice).include?(option)

  def default(choice)
    value = @data.dig("default", choice)
    list = offered(choice)
    return value if list.include?(value)

    list.include?(DEFAULTS[choice]) ? DEFAULTS[choice] : list.first
  end

  # One option offered: not a choice on a stipend.
  def fixed?(choice) = offered(choice).size == 1

  def monthly_day = clamp_day(@data["monthly_day"] || PAY_DAY_DEFAULTS["monthly_day"])
  def twice_days = days(@data["twice_days"], PAY_DAY_DEFAULTS["twice_days"], 2)
  def times_days = days(@data["times_days"], PAY_DAY_DEFAULTS["times_days"], nil)
  def weekday = (@data["weekday"] || PAY_DAY_DEFAULTS["weekday"]).to_i.clamp(0, 6)

  # The pay days a new stipend of this frequency starts with.
  def pay_days_for(frequency)
    case frequency
    when "monthly" then [ monthly_day ]
    when "twice_monthly" then twice_days
    when "times_monthly" then times_days
    else []
    end
  end

  def label(choice, option) = LABELS.dig(choice, option) || option.to_s.humanize

  # Saves the rules from Staffing settings' form. Each choice keeps at least
  # one option; a default that isn't offered falls to the first that is.
  def self.write!(organization, enabled:, offered:, defaults:, monthly_day: nil, twice_days: nil, times_days: nil, weekday: nil)
    offered_clean = OPTIONS.to_h do |choice, all|
      list = all & Array(offered&.dig(choice)).map(&:to_s)
      [ choice, list.presence || all ]
    end
    default_clean = OPTIONS.to_h do |choice, _all|
      value = defaults&.dig(choice).to_s
      [ choice, offered_clean[choice].include?(value) ? value : (offered_clean[choice].include?(DEFAULTS[choice]) ? DEFAULTS[choice] : offered_clean[choice].first) ]
    end
    current = new(organization)
    data = {
      "offered" => offered_clean, "default" => default_clean,
      "monthly_day" => monthly_day.present? ? current.send(:clamp_day, monthly_day) : current.monthly_day,
      "twice_days" => twice_days.present? ? current.send(:days, twice_days, current.twice_days, 2) : current.twice_days,
      "times_days" => times_days.present? ? current.send(:days, times_days, current.times_days, nil) : current.times_days,
      "weekday" => weekday.present? ? weekday.to_i.clamp(0, 6) : current.weekday
    }
    organization.update!(stipends_enabled: enabled, stipend_rules: data)
  end

  # "the 1st", "the 15th", "the last day".
  def self.day_words(day)
    day.to_i >= LAST_DAY ? "the last day" : "the #{day.to_i.ordinalize}"
  end

  def self.days_words(days)
    Array(days).map { |d| day_words(d) }.to_sentence
  end

  private

  def clamp_day(day)
    day = day.to_i
    day >= LAST_DAY ? LAST_DAY : day.clamp(1, 28)
  end

  # A list of days of the month, sorted, without repeats. Text like
  # "1, 8, 15, 22" works too.
  def days(value, fallback, exactly)
    tokens = value.is_a?(String) ? value.split(/[^0-9a-z]+/i) : Array(value)
    list = tokens.reject(&:blank?).filter_map { |d| d.to_s =~ /\Alast\z/i ? LAST_DAY : (clamp_day(d) if d.to_s =~ /\A\d+\z/) }.uniq.sort
    return fallback if list.empty? || (exactly && list.size != exactly)

    list
  end
end
