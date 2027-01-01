# frozen_string_literal: true

namespace :patrons do
  desc "Build patrons for every organization on Pro that uses Ticketing (1.7), one job per organization"
  task backfill: :environment do
    Organization.find_each do |organization|
      next unless Patrons.for?(organization)

      PatronsBackfillJob.perform_later(organization.id)
      puts "Queued #{organization.name}"
    end
  end
end
