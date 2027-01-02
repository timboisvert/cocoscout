# frozen_string_literal: true

# These passes changed (WalletPasses.changed!): every iPhone holding one is
# sent Apple's empty notice, and comes back to our web service for the new
# pass. A phone that no longer holds the pass is forgotten.
class WalletPassApplePushJob < ApplicationJob
  queue_as :default

  def perform(pass_ids)
    return unless WalletPasses.apple?

    registrations = WalletPassRegistration.where(wallet_pass_id: pass_ids).to_a
    return if registrations.empty?

    WalletPasses::ApplePush.open do |push|
      # One notice per phone, however many of its passes changed.
      registrations.group_by(&:push_token).each do |push_token, rows|
        result = push.deliver(push_token)
        WalletPassRegistration.where(id: rows.map(&:id)).delete_all if result.gone?
      end
    end
  end
end
