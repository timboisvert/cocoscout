# frozen_string_literal: true

# Sends a year's letters to donors (1.6, Nonprofits): one to each email
# address that has not had its letter yet, each kept as a DonationLetter
# so nobody gets two. keys narrows it to chosen donors, and sends theirs
# again when asked by hand.
class DonationLettersJob < ApplicationJob
  queue_as :default

  def perform(organization_id, year, sent_by_id = nil, keys = nil, again: false)
    organization = Organization.find_by(id: organization_id)
    return unless organization&.nonprofit_status&.nonprofit?

    donor_year = DonorYear.new(organization, year)
    donors = keys ? donor_year.to_send.select { |donor| keys.include?(donor.key) } : donor_year.to_send
    donors.each do |donor|
      letter = organization.donation_letters.find_or_initialize_by(year: year.to_i, donor_key: donor.key)
      next if letter.sent? && !again

      letter.update!(donor_email: donor.email, donor_name: donor.name, total_cents: donor.total_cents, donations_count: donor.count,
                     sent_at: Time.current, sent_by_id: sent_by_id)
      DonationLetterMailer.letter(organization, year.to_i, donor.key).deliver_later
    end
  end
end
