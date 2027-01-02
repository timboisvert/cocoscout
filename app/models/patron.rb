# frozen_string_literal: true

# One person who purchased or gave at an organization (the 1.7 plan's §3):
# their tickets, memberships, season seats, passes, certificates, donations,
# courses, and waitlists, under every email the patron has, with the team's
# notes. Made and found only through Patrons.attach!.
#
# A patron is never a follower by being a patron: hearing from the
# organization is the Follower's own consent.
class Patron < ApplicationRecord
  ORIGINS = %w[purchase donation received].freeze

  belongs_to :organization
  belongs_to :person, optional: true
  belongs_to :household, class_name: "PatronHousehold", foreign_key: :patron_household_id, optional: true, inverse_of: :patrons

  has_many :emails, class_name: "PatronEmail", dependent: :destroy, inverse_of: :patron
  has_many :notes, class_name: "PatronNote", dependent: :destroy, inverse_of: :patron
  has_many :ticket_orders, dependent: :nullify
  has_many :ticket_memberships, dependent: :nullify
  has_many :ticket_subscriptions, dependent: :nullify
  has_many :ticket_donations, dependent: :nullify
  has_many :ticket_pass_holdings, dependent: :nullify
  has_many :ticket_gift_certificates, dependent: :nullify
  # Tickets someone transferred or gave to this patron (TicketTransfers).
  has_many :ticket_transfers, dependent: :nullify
  has_many :ticket_waitlist_entries, dependent: :nullify
  has_many :ticket_group_bookings, dependent: :nullify
  has_many :course_registrations, dependent: :nullify

  validates :origin, inclusion: { in: ORIGINS }

  scope :members, -> { where(member: true) }
  scope :subscribers, -> { where(subscriber: true) }
  scope :givers, -> { where("patrons.given_cents > 0") }

  # Name, any of the patron's emails, or phone.
  scope :matching, ->(typed) {
    like = "%#{sanitize_sql_like(typed.to_s.strip)}%"
    digits = typed.to_s.gsub(/\D/, "")
    by_phone = digits.length >= 4 ? where("regexp_replace(patrons.phone, '\\D', '', 'g') LIKE ?", "%#{digits}%") : none
    where("patrons.name ILIKE ?", like)
      .or(where(id: PatronEmail.where("patron_emails.email ILIKE ?", like).select(:patron_id)))
      .or(by_phone)
  }

  def display_name
    name.presence || primary_email.presence || "No name"
  end

  def initials
    words = display_name.split(/[\s@.]+/).compact_blank
    (words.size > 1 ? words.first[0] + words.last[0] : words.first.to_s[0, 2]).upcase
  end

  def first_name
    name.to_s.split.first.presence || display_name
  end

  # The first email the patron was known by.
  def primary_email
    emails.min_by(&:id)&.email
  end

  def email_list
    emails.sort_by(&:id).map(&:email)
  end

  def household_members
    household ? household.patrons.where.not(id: id).order(:name).to_a : []
  end
end
