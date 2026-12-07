# frozen_string_literal: true

# The fill-ins an email's words may carry: {{first_name}}, or
# {{first_name|friend}} with the word to use when the name isn't known.
# The composer's picker lists them; EmailBlockViews fills them per reader.
module EmailFillIns
  # name => [what the picker calls it, what a reader sees when it's unknown]
  NEWSLETTER = {
    "first_name" => [ "First name", "there" ],
    "organization_name" => [ "Your organization's name", "" ]
  }.freeze
  SCOUTING = {
    "first_name" => [ "First name", "there" ],
    "organization_name" => [ "The reader's organization", "your organization" ],
    "followers" => [ "How many followers the reader's organization has", "your" ],
    # The reader's own numbers (ScoutingReportNumbers); zero reads as the word.
    "dates_on_sale" => [ "How many of its dates are on sale", "your" ],
    "tickets_sold" => [ "How many tickets it sold in the last 30 days", "your" ],
    "emails_left" => [ "How many emails to followers it has left", "your" ]
  }.freeze
  DEFAULTS = NEWSLETTER.merge(SCOUTING).transform_values(&:last).freeze
  # {{name}} or {{name|the word when it is missing}}.
  PATTERN = /\{\{\s*([a-z_]+)\s*(?:\|\s*([^}]*?)\s*)?\}\}/

  # Plain words with their fill-ins filled: the value, or the word typed for
  # when it is missing, or the fill-in's own.
  def self.fill(words, values)
    words.to_s.gsub(PATTERN) do
      name, missing = Regexp.last_match(1), Regexp.last_match(2)
      values[name].presence || missing.presence || DEFAULTS.fetch(name, "")
    end
  end

  def self.for(email) = email.scouting_report? ? SCOUTING : NEWSLETTER
end
