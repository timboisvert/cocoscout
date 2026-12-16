# frozen_string_literal: true

# Someone to talk to at a lead.
class LeadContact < ApplicationRecord
  belongs_to :lead

  normalizes :email, with: ->(email) { email.to_s.strip.downcase.presence }
  normalizes :name, :title, :phone, with: ->(value) { value.to_s.squish.presence }

  validates :email, format: { with: URI::MailTo::EMAIL_REGEXP, message: "Enter an email address, like hello@example.com." }, allow_nil: true

  before_create { self.main = true if lead.lead_contacts.where(main: true).none? }

  def main!
    transaction do
      lead.lead_contacts.where.not(id: id).update_all(main: false)
      update!(main: true)
    end
  end
  def first_name = name.to_s.split.first.presence
end
