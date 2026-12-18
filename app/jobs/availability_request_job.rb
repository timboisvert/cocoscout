# frozen_string_literal: true

# Sends a request for availability, or its reminder, to each person.
class AvailabilityRequestJob < ApplicationJob
  queue_as :default

  def perform(request_id, template_key)
    request = AvailabilityRequest.find_by(id: request_id) or return
    AvailabilityRequests.deliver!(request, template_key)
  end
end
