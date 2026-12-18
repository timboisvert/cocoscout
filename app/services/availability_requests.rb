# frozen_string_literal: true

# Requesting availability, and reminding whoever has not answered. Each
# person gets a notification and an email (the "availability_requested" and
# "availability_reminder" templates), and answers on My Tasks.
module AvailabilityRequests
  module_function

  # The people a request would go to: everyone the production casts from
  # who has an account, or only those who have not answered every date.
  def people_for(production, shows, everyone: false)
    people = production.cast_from_people.where(archived_at: nil).where.not(user_id: nil).order(:name).to_a
    return people if everyone || shows.empty?

    dates = shows.map(&:id)
    answered = ShowAvailability.where(show_id: dates, available_entity_type: "Person", available_entity_id: people.map(&:id))
                               .where.not(status: :unset).group(:available_entity_id).count
    people.reject { |person| answered[person.id].to_i >= dates.size }
  end

  def create(production:, shows:, by:, reply_by:, note: nil, everyone: false)
    request = AvailabilityRequest.new(organization: production.organization, production: production, requested_by: by,
                                      reply_by: reply_by, note: note.to_s.strip.presence, show_ids: shows.map(&:id),
                                      person_ids: people_for(production, shows, everyone: everyone).map(&:id))
    AvailabilityRequestJob.perform_later(request.id, "availability_requested") if request.save
    request
  end

  def remind(request)
    return 0 if request.waiting_people.empty?

    request.update!(reminded_at: Time.current)
    AvailabilityRequestJob.perform_later(request.id, "availability_reminder")
    request.waiting_people.size
  end

  def deliver!(request, template_key)
    people = template_key == "availability_reminder" ? request.waiting_people : request.people
    shows = request.coming_shows
    return 0 if shows.empty?

    dates = "<ul>#{shows.map { |show| "<li>#{ERB::Util.h(show.date_and_time.strftime('%A, %B %-d at %-l:%M %p'))}</li>" }.join}</ul>"
    people.each do |person|
      ContentTemplateService.deliver(
        template_key: template_key, sender: nil, recipients: [ person ], organization: request.organization, production: request.production,
        notification: { category: "casting", path: "/my/tasks" },
        variables: { recipient_name: person.first_name.presence || "there", organization_name: request.organization.name,
                     production_name: request.production.name, dates: dates, reply_by: request.reply_by.strftime("%A, %B %-d"),
                     note: ERB::Util.h(request.note.to_s).presence, answer_url: Rails.application.routes.url_helpers.my_tasks_url(**Rails.application.config.action_mailer.default_url_options.to_h) }
      )
    end
    people.size
  end
end
