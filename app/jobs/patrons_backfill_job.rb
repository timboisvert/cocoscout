# frozen_string_literal: true

# Builds an organization's patrons from every past record by email, and
# works out their figures (Patrons.backfill!). Run once per organization
# when 1.7 ships (rake patrons:backfill) and again each night by
# PatronsNightlyJob, which also picks up records settled without callbacks.
class PatronsBackfillJob < ApplicationJob
  queue_as :default

  def perform(organization_id)
    organization = Organization.find_by(id: organization_id)
    Patrons.backfill!(organization) if organization
  end
end
