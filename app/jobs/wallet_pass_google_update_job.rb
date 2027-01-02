# frozen_string_literal: true

# These passes changed (WalletPasses.changed!): the ones saved to Google
# Wallet are sent to Google as they are now, and Google brings each phone up
# to date. A refunded, voided, or moved ticket becomes inactive there.
class WalletPassGoogleUpdateJob < ApplicationJob
  queue_as :default
  retry_on WalletPasses::Google::Error, wait: :polynomially_longer, attempts: 5

  def perform(pass_ids)
    return unless WalletPasses.google?

    WalletPass.in_google.where(id: pass_ids).includes(ticket: [ :ticket_tier, :seat, :seat_section, { ticket_order: [], ticket_listing: [ :organization, { show: %i[location location_space] } ] } ])
              .find_each { |pass| WalletPasses::Google.update_object(pass) }
  end
end
