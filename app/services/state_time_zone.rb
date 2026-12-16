# frozen_string_literal: true

# The time zone most of a state or province keeps, for a venue nobody has
# given one: a show a performer adds is at the venue's own time.
module StateTimeZone
  ZONES = {
    "America/New_York" => %w[CT DC DE FL GA IN KY MA MD ME MI NC NH NJ NY OH PA RI SC VA VT WV],
    "America/Chicago" => %w[AL AR IA IL KS LA MN MO MS ND NE OK SD TN TX WI],
    "America/Denver" => %w[CO ID MT NM UT WY],
    "America/Phoenix" => %w[AZ],
    "America/Los_Angeles" => %w[CA NV OR WA],
    "America/Anchorage" => %w[AK],
    "Pacific/Honolulu" => %w[HI],
    "America/Toronto" => %w[ON QC NU],
    "America/Winnipeg" => %w[MB],
    "America/Regina" => %w[SK],
    "America/Edmonton" => %w[AB NT],
    "America/Vancouver" => %w[BC YT],
    "America/Halifax" => %w[NB NS PE],
    "America/St_Johns" => %w[NL]
  }.flat_map { |zone, states| states.map { |state| [ state, zone ] } }.to_h.freeze

  def self.for(state) = ZONES.fetch(state.to_s.strip.upcase, "America/Chicago")
end
