# frozen_string_literal: true

# An address Sales never writes to again, on this sheet or any later one. A
# list of its own: never shared with Newsletters or The Scouting Report, and
# never passed on.
class SalesStop < ApplicationRecord
  REASONS = { "unsubscribed" => "Unsubscribed", "asked" => "Replied to stop", "bounced" => "Bounced", "complained" => "Marked as spam", "by_hand" => "Added by hand" }.freeze

  belongs_to :lead, optional: true

  normalizes :email, with: ->(email) { email.to_s.strip.downcase }

  validates :email, presence: true, uniqueness: true
  validates :reason, inclusion: { in: REASONS.keys }

  # Anyone whose mail from an organization bounced or was marked as spam is
  # left out here as well.
  def self.stopped?(email)
    address = email.to_s.strip.downcase
    exists?(email: address) || EmailSuppression.suppressed?(address)
  end

  def self.stop!(email, reason:, lead: nil)
    stop = create_or_find_by!(email: email) { |row| row.assign_attributes(reason: reason, lead: lead) }
    Lead.joins(:lead_contacts).where(lead_contacts: { email: stop.email }).distinct.find_each do |one|
      next one.stop_emails! if one.won? || one.stage.in?(%w[talking unsubscribed]) && reason == "bounced"

      reason == "bounced" ? one.stop_emails! : one.move_to!("unsubscribed", because: "#{REASONS.fetch(reason)}. #{stop.email} is never written to again.")
    end
    stop
  rescue ActiveRecord::RecordInvalid
    find_by!(email: email.to_s.strip.downcase)
  end
end
