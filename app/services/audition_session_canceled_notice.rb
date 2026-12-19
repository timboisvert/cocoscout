# frozen_string_literal: true

# Tells an audition's team that someone canceled the session they chose
# themselves (1.5.3; Tim, 2026-12-19: "Yes, notify the team"). A
# notification, never an email. The team is whoever is notified of the
# production (its whole team when nobody has chosen), or for the
# organization's own audition, its owner and managers.
class AuditionSessionCanceledNotice
  KEY = "audition_session_canceled"

  def self.deliver(person:, session:)
    cycle = session.audition_cycle
    organization = cycle.organization || cycle.production&.organization
    zone = organization&.time_zone.presence || Time.zone.name
    at = session.start_at.in_time_zone(zone)
    path = Rails.application.routes.url_helpers.manage_audition_sessions_path(cycle)
    variables = { person_name: person.name, audition_name: cycle.display_name,
                  session_words: at.strftime("%A, %B %-d at %-l:%M %p"), sessions_url: path }

    team(cycle, organization).each do |user|
      Notifier.deliver(user: user, category: "signups", kind: KEY, template_key: KEY, path: path,
                       organization: organization, subject: cycle, variables: variables)
    rescue StandardError => e
      # A notice that can't be sent never undoes the cancel.
      Rails.logger.error("[AuditionSessionCanceledNotice] cycle #{cycle.id} user #{user.id}: #{e.class}: #{e.message}")
    end
  end

  def self.team(cycle, organization)
    return ProductionNotificationSetting.users_to_notify(cycle.production, whole_team_if_none: true) if cycle.production

    ids = organization.organization_roles.where(company_role: "manager").pluck(:user_id) + [ organization.owner_id ]
    User.where(id: ids.compact.uniq).to_a
  end
end
