# frozen_string_literal: true

# A show placed inside another one (Role#guest_show): when the bigger show's
# cast is notified, the people on the smaller show's contract are notified
# too, once, that their show is part of it and when (Tim, 2026-12-18).
# Without a contract, the people cast in the smaller show hear it.
module GuestShowNotice
  TEMPLATE = { key: "guest_show_placed", name: "A show is part of a bigger one (to the contract's people)", category: "casting", channel: "both",
               subject: "[{{host_name}}] {{show_name}} is part of this show",
               push_body: "{{show_name}} is part of {{host_name}} on {{date}}, {{times}}.",
               body: %(<p>Hi {{recipient_name}},</p><p><strong>{{show_name}}</strong> is part of <strong>{{host_name}}</strong> on {{date}}, from {{times}}.</p><p>Your own cast, your times, and your pay are as your show and its contract have them.</p><p>{{organization_name}}</p>),
               variables: %w[recipient_name organization_name host_name show_name date times].map { |name| { "name" => name, "description" => name.humanize } } }.freeze

  module_function

  def ensure!(overwrite: false)
    template = ContentTemplate.find_or_initialize_by(key: TEMPLATE[:key])
    return if template.persisted? && !overwrite

    template.assign_attributes(TEMPLATE.slice(:name, :category, :channel, :subject, :body).merge(template_type: "structured", active: true, available_variables: TEMPLATE[:variables]))
    template.push_body = TEMPLATE[:push_body] if template.has_attribute?(:push_body)
    template.save!
  end

  def people_for(guest)
    contract = guest.space_rental&.contract
    people = contract ? contract.people.to_a : []
    people = Person.where(id: guest.show_person_role_assignments.where(assignable_type: "Person").select(:assignable_id)).to_a if people.empty?
    people.select { |person| person.user_id.present? }
  end

  def deliver!(host)
    host.available_roles.select { |role| role.guest_show_id && role.guest_notified_at.nil? }.sum do |role|
      guest = role.guest_show or next 0
      people = people_for(guest)
      people.each do |person|
        ContentTemplateService.deliver(
          template_key: TEMPLATE[:key], sender: nil, recipients: [ person ], organization: host.production.organization, production: guest.production,
          notification: { category: "casting", path: "/my/contracts" },
          variables: { recipient_name: person.first_name.presence || "there", organization_name: host.production.organization.name,
                       host_name: host.display_name.presence || host.production.name, show_name: role.name,
                       date: host.date_and_time.strftime("%A, %B %-d"), times: SpotTimes.words(role) }
        )
      end
      role.update_columns(guest_notified_at: Time.current)
      people.size
    end
  end
end
