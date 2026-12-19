# frozen_string_literal: true

# Requesting availability, and reminding whoever has not answered. Each
# person gets a notification and an email (the "availability_requested" and
# "availability_reminder" templates), and answers on My Tasks.
module AvailabilityRequests
  module_function

  # Who a request may go to, for its window (Tim, 2026-12-19: "we would only
  # get availability from people when we ... create an availability request
  # and ... choose them"): everyone the production casts from with an
  # account, by pool, its own first, then pools kept for chosen productions,
  # then pools any production may use. Ticked to begin with: the people it
  # asks without a request (CastFrom::ASKED_PAIRS) who have not answered
  # every date. Someone reached only through a pool any production may use
  # is asked only if ticked.
  Choice = Struct.new(:person, :pool_ids, :ticked, keyword_init: true)
  List = Struct.new(:pools, :people, keyword_init: true)

  def choices(production, shows)
    people = people_for(production, shows, everyone: true)
    missing = people_for(production, shows).map(&:id).to_set
    asked = CastFrom.asked_person_ids([ production.id ]).to_set
    pools = [ production.talent_pool, *production.used_pools.sort_by { |pool| [ pool.any_production? ? 1 : 0, pool.display_name.downcase ] } ].uniq
    member_of = TalentPoolMembership.where(talent_pool_id: pools.map(&:id), member_type: "Person", member_id: people.map(&:id))
                                    .pluck(:member_id, :talent_pool_id).group_by(&:first).transform_values { |rows| rows.map(&:last) }
    choices = people.map { |person| Choice.new(person: person, pool_ids: member_of[person.id] || [], ticked: asked.include?(person.id) && missing.include?(person.id)) }
    List.new(pools: pools.select { |pool| choices.any? { |choice| choice.pool_ids.include?(pool.id) } }, people: choices)
  end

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

  # person_ids: who was ticked; only people the production casts from, with
  # an account, are asked.
  def create(production:, shows:, by:, reply_by:, person_ids:, note: nil)
    chosen = Array(person_ids).map(&:to_i).to_set
    request = AvailabilityRequest.new(organization: production.organization, production: production, requested_by: by,
                                      reply_by: reply_by, note: note.to_s.strip.presence, show_ids: shows.map(&:id),
                                      person_ids: people_for(production, shows, everyone: true).map(&:id).select { |id| chosen.include?(id) })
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
