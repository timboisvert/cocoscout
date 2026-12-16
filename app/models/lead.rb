# frozen_string_literal: true

# An organization that could use CocoScout (Superadmin, Sales, Leads): who to
# talk to, what has happened, and the one next thing to do, from a name on a
# sheet to an organization selling tickets.
class Lead < ApplicationRecord
  STAGES = {
    "new" => "New", "chosen" => "Chosen", "emailing" => "Emailing", "talking" => "Talking", "signed_up" => "Signed up", "selling" => "Selling",
    "not_now" => "Not now", "not_a_fit" => "Not a fit", "unsubscribed" => "Unsubscribed"
  }.freeze
  # What a person sets by hand. The rest are set by what happens.
  BY_HAND = %w[new chosen talking not_now not_a_fit].freeze
  # Stages the program writes to.
  WRITTEN_TO = %w[chosen emailing].freeze
  WON = %w[signed_up selling].freeze
  FREE_MAIL = %w[gmail.com googlemail.com yahoo.com ymail.com aol.com hotmail.com outlook.com live.com msn.com icloud.com me.com mac.com comcast.net
                 att.net verizon.net sbcglobal.net bellsouth.net proton.me protonmail.com].freeze

  belongs_to :sales_program, optional: true
  belongs_to :sales_rep, optional: true
  belongs_to :lead_import, optional: true
  belongs_to :signed_up_user, class_name: "User", optional: true
  belongs_to :organization, optional: true
  has_many :lead_contacts, dependent: :delete_all
  has_one :main_contact, -> { order(main: :desc, id: :asc) }, class_name: "LeadContact"
  has_many :lead_events, dependent: :delete_all
  has_many :lead_matches, dependent: :delete_all
  has_many :sales_emails, dependent: :delete_all
  has_many :sales_assignments, dependent: :nullify

  normalizes :name, :kind, :city, :ticketing_site, :next_step, :source, :email_found_at, with: ->(value) { value.to_s.squish.presence }
  normalizes :sentence, with: ->(value) { value.to_s.squish.presence }
  normalizes :state, with: ->(value) { UsStates.code(value) || value.to_s.squish.presence }
  normalizes :website, with: ->(value) { value.to_s.strip.presence }

  validates :name, presence: { message: "Enter the organization's name." }
  validates :stage, inclusion: { in: STAGES.keys }

  before_validation { self.token ||= SecureRandom.alphanumeric(10) }
  before_validation { self.time_zone ||= StateTimeZone.for(state) }
  before_save { self.stage_changed_at = Time.current if stage_changed? || new_record? }

  scope :with_email, -> { where(id: LeadContact.where.not(email: nil).select(:lead_id)) }
  scope :without_email, -> { where.not(id: LeadContact.where.not(email: nil).select(:lead_id)) }
  scope :found, lambda { |text|
    like = "%#{sanitize_sql_like(text.to_s.squish)}%"
    where("leads.name ILIKE :q OR leads.city ILIKE :q OR leads.id IN (:people)", q: like,
                                                                                 people: LeadContact.where("email ILIKE :q OR name ILIKE :q", q: like).select(:lead_id))
  }

  def self.domain_of(text)
    host = text.to_s.strip.downcase.sub(%r{\A[a-z]+://}, "").split("@").last.to_s.split(%r{[/?#]}).first.to_s.sub(/\Awww\./, "")
    host.include?(".") ? host : nil
  end

  # The part of a web address that says whose it is, or nil for free mail.
  def self.own_domain(text) = domain_of(text)&.then { |domain| domain unless FREE_MAIL.include?(domain) }

  def stage_name = STAGES.fetch(stage)
  def email = main_contact&.email
  def phone = main_contact&.phone
  def zone = ActiveSupport::TimeZone[time_zone.presence || "America/Chicago"] || Time.zone
  def city_and_state = [ city, UsStates.name(state) || state ].compact_blank.join(", ")
  def about = [ kind, city_and_state.presence ].compact_blank.join(" · ")
  def won? = WON.include?(stage)
  def stopped? = email.present? && SalesStop.stopped?(email)

  # The address came from a page that isn't the organization's own, so a
  # person checks it before writing to it.
  def email_found_elsewhere?
    page = self.class.domain_of(email_found_at)
    return false if page.nil? || email.blank?

    [ website, email ].filter_map { |own| self.class.domain_of(own) }.none? { |own| page == own || page.end_with?(".#{own}") || own.end_with?(".#{page}") }
  end

  def note!(kind, body, by: nil, at: Time.current) = lead_events.create!(kind: kind, body: body, user: by, happened_at: at)

  # A stage someone chose, or that something that happened set.
  def move_to!(new_stage, by: nil, because: nil)
    return if new_stage == stage

    transaction do
      update!(stage: new_stage, **(new_stage == "chosen" ? { chosen_at: Time.current } : {}), **(new_stage == "not_now" ? {} : { write_again_on: nil }))
      note!("stage", because || "Moved to #{stage_name}.", by: by)
      stop_emails! unless WRITTEN_TO.include?(new_stage)
    end
  end

  # What hasn't gone out never will.
  def stop_emails! = sales_emails.where(kind: "program", status: SalesEmail::WAITING).update_all(status: "stopped", updated_at: Time.current)
end
