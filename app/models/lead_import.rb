# frozen_string_literal: true

# A sheet of leads on its way in: its rows as they were, how its columns
# match, and what someone chose for the rows that needed a look. Nothing is
# a lead until "Add" is pressed, and nobody is written to by it.
class LeadImport < ApplicationRecord
  STATUSES = %w[columns review added undone].freeze
  FIELDS = {
    "name" => "Organization", "city" => "City", "state" => "State", "country" => "Country", "kind" => "Kind", "email" => "Email",
    "email_found_at" => "Where the email was found", "contact_name" => "Contact", "contact_title" => "Contact's title", "phone" => "Phone",
    "website" => "Website", "ticketing_site" => "Ticketing site", "notes" => "Notes"
  }.freeze
  # Words in a heading, tried in this order.
  GUESSES = [
    [ "email_found_at", /source.*(url|email)|found|email.*(source|url)/i ], [ "email", /e-?mail/i ], [ "phone", /phone|tel\b|mobile/i ],
    [ "contact_title", /title|position|job/i ], [ "contact_name", /contact|person|first.?name|full.?name/i ], [ "ticketing_site", /ticket/i ],
    [ "website", /web|site|url|domain/i ], [ "city", /city|town/i ], [ "state", /state|province|region/i ], [ "country", /country/i ],
    [ "kind", /type|kind|category/i ], [ "notes", /note|description|comment|about/i ], [ "name", /organi[sz]ation|company|venue|theat|name|business/i ]
  ].freeze

  belongs_to :created_by, class_name: "User", optional: true
  has_many :leads, dependent: :nullify

  validates :status, inclusion: { in: STATUSES }

  before_create :match_columns

  def value(row, field)
    column = columns[field]
    column.present? ? row[headers.index(column).to_i].to_s.squish.presence : nil
  end

  def added? = status == "added"

  # Until one of its leads has been worked.
  def can_undo? = added? && leads.where.not(stage: %w[new]).none? && SalesEmail.where(lead_id: leads.select(:id)).none?

  def undo!
    transaction do
      leads.destroy_all
      update!(status: "undone")
    end
  end

  private

  # The same headings as a sheet before: matched the way that one was.
  def match_columns
    return if columns.present?

    before = self.class.where(status: "added").order(:id).reverse_order.find { |other| other.headers == headers }
    self.columns = before&.columns || guessed_columns
    self.source ||= before&.source
  end

  def guessed_columns
    left = headers.dup
    GUESSES.each_with_object({}) do |(field, words), matched|
      heading = left.find { |one| one.match?(words) }
      next unless heading

      matched[field] = heading
      left.delete(heading)
    end
  end
end
