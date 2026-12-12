# frozen_string_literal: true

# Sends one batch of contract date changes to each contract's contractor
# side (ContractDateNotices), a minute after the first change in it, so the
# rest of the request's changes are in by then.
class ContractDateNoticesJob < ApplicationJob
  queue_as :default

  def perform(batch)
    ContractDateNotices.deliver_batch(batch)
  end
end
