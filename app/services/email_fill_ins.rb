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
    "followers" => [ "How many followers the reader's organization has", "your" ]
  }.freeze
  DEFAULTS = NEWSLETTER.merge(SCOUTING).transform_values(&:last).freeze

  def self.for(email) = email.scouting_report? ? SCOUTING : NEWSLETTER
end
