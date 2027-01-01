# frozen_string_literal: true

# A date moved, changed rooms, or was canceled (WalletPasses.show_changed!):
# what Google Wallet shows for the date is brought up to date, with a
# message to the phones holding its tickets when it's news ("moved" or
# "canceled").
class WalletPassGoogleClassJob < ApplicationJob
  queue_as :default
  retry_on WalletPasses::Google::Error, wait: :polynomially_longer, attempts: 5

  def perform(listing_id, notice = nil)
    return unless WalletPasses.google?

    listing = TicketListing.find_by(id: listing_id) or return
    WalletPasses::Google.update_class(listing, notice: notice)
  end
end
