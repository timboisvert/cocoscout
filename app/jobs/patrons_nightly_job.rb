# frozen_string_literal: true

# Each night: every organization that has patrons gets any record with no
# patron attached, and every patron's figures worked out again.
class PatronsNightlyJob < ApplicationJob
  queue_as :default

  def perform
    TicketingProfile.where(enabled: true).pluck(:organization_id).each { |id| PatronsBackfillJob.perform_later(id) }
  end
end
