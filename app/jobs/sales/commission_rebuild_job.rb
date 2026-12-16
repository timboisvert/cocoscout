# frozen_string_literal: true

module Sales
  # An organization's rep, or their first or last day, changed: its
  # commission is worked out again. A month that closed stays as it was.
  class CommissionRebuildJob < ApplicationJob
    queue_as :background

    def perform(organization_id)
      organization = Organization.find_by(id: organization_id)
      CommissionPoster.rebuild!(organization) if organization
    end
  end
end
