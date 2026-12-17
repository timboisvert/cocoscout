# frozen_string_literal: true

# Someone who sells CocoScout (Superadmin, Sales). They earn 20% of
# CocoScout's fee on what an organization of theirs sells in its first year
# of selling, and 10% after that, until the commission is ended (Tim,
# 2026-12-16). Andie is the first and only one.
#
# Their sales emails go out from an inbox of their own, which they connect
# once (Sales::Inbox). Never an address at cocoscout.com: those send tickets
# and sign-in codes.
class SalesRep < ApplicationRecord
  INBOX_STATUSES = %w[none connected error].freeze

  belongs_to :user, optional: true
  has_many :sales_assignments, dependent: :restrict_with_exception
  has_many :commission_entries, dependent: :restrict_with_exception
  has_many :commission_months, dependent: :restrict_with_exception
  has_many :leads, dependent: :nullify
  has_many :sales_emails, dependent: :nullify

  encrypts :inbox_credentials
  normalizes :name, with: ->(name) { name.squish }
  normalizes :inbox_email, with: ->(email) { email.to_s.strip.downcase.presence }

  validates :name, presence: { message: "Enter the rep's name." }
  validates :inbox_status, inclusion: { in: INBOX_STATUSES }
  validates :first_year_percent, :later_percent, numericality: { only_integer: true, in: 0..100, message: "Enter a percentage from 0 to 100." }

  scope :current, -> { where(ended_on: nil).or(where(ended_on: Date.current..)).order(:id) }

  def self.for(user) = user && find_by(user_id: user.id)

  def current? = ended_on.nil? || ended_on >= Date.current
  def first_name = name.split.first
  # Who their emails say they're from (Tim, 2026-12-17: "Andy at Coco Scout
  # here instead"). Their full name is in the signature.
  def sender_name = "#{first_name} at CocoScout"
  def inbox_connected? = inbox_status == "connected"

  def inbox_tokens = inbox_credentials.present? ? JSON.parse(inbox_credentials) : {}
  def inbox_tokens=(tokens)
    self.inbox_credentials = tokens.to_json
  end

  # Their last day: nothing sold after it counts, for any organization.
  def leave!(on)
    transaction do
      update!(ended_on: on)
      sales_assignments.where(ends_on: nil).or(sales_assignments.where(ends_on: (on + 1)..)).find_each { |assignment| assignment.end!(on) }
    end
  end
end
