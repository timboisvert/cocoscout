# frozen_string_literal: true

# One iPhone holding one pass: where to send the notice that it changed
# (Apple's web service for passes, AppleWalletServiceController).
class WalletPassRegistration < ApplicationRecord
  belongs_to :wallet_pass

  validates :device_library_identifier, :push_token, presence: true
end
