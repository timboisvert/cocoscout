# frozen_string_literal: true

module Sales
  # A new organization nobody's link brought: does it look like a lead?
  class LeadMatchJob < ApplicationJob
    queue_as :background

    def perform(organization_id)
      organization = Organization.find_by(id: organization_id)
      Linker.look_for_a_match!(organization) if organization
    end
  end
end
