# frozen_string_literal: true

# A contracted show placed inside another one (Role#guest_show): the people
# on its contract can be notified, once, that their show is part of the
# bigger one and when. It is a ticked line in the Notify window, never sent
# unseen, and nothing is sent for one of the organization's own productions'
# shows: its cast hears through its own casting (Tim, 2026-12-18).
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

  # The contractor and the people on the contract who can be reached. None
  # without a contract.
  def people_for(guest)
    contract = guest&.space_rental&.contract
    contract ? contract.people_with_access.select { |person| person.user_id.present? } : []
  end

  # The spots of this date whose contract has not been notified: [role, people]
  def pending(host)
    host.available_roles.select { |role| role.guest_show_id && role.guest_notified_at.nil? }
        .filter_map { |role| (people = people_for(role.guest_show)).any? ? [ role, people ] : nil }
  end

  # Only the spots ticked in the Notify window (role ids).
  def deliver!(host, role_ids)
    wanted = Array(role_ids).map(&:to_i)
    pending(host).select { |role, _| wanted.include?(role.id) }.sum do |role, people|
      guest = role.guest_show
      people.each do |person|
        ContentTemplateService.deliver(
          template_key: TEMPLATE[:key], sender: nil, recipients: [ person ], organization: host.production.organization, production: guest.production,
          notification: { category: "casting", path: "/my/contracts" },
          variables: { recipient_name: person.first_name.presence || "there", organization_name: host.production.organization.name,
                       host_name: host.display_name.presence || host.production.name, show_name: role.spot_title,
                       date: host.date_and_time.strftime("%A, %B %-d"), times: SpotTimes.words(role) }
        )
      end
      role.update_columns(guest_notified_at: Time.current)
      people.size
    end
  end
end
