# frozen_string_literal: true

# Sixty days before a nonprofit's sales tax exemption certificate's last
# day, its owner and managers get one notification (1.6). Once for each
# last day: a renewed certificate, with a new date, is reminded about
# again when its own time comes. A notification, never an email.
class NonprofitCertificateReminderJob < ApplicationJob
  queue_as :default

  DAYS_AHEAD = 60

  def perform(today = Date.current)
    NonprofitProfile.where(exemption_expires_on: today..(today + DAYS_AHEAD))
                    .where("exemption_reminded_for IS NULL OR exemption_reminded_for <> exemption_expires_on")
                    .includes(:organization).find_each do |profile|
      organization = profile.organization
      certificate = organization.nonprofit_status.certificate
      next unless certificate

      variables = { "organization_name" => organization.name, "state" => certificate.state_name.to_s,
                    "last_day" => certificate.expires_on.strftime("%B %-d, %Y") }
      path = Rails.application.routes.url_helpers.section_manage_organization_path(organization, section: "nonprofit")
      TicketingNotifications.new(organization).managers.each do |user|
        Notifier.deliver(user: user, category: "ticketing_money", kind: "certificate_expiring", template_key: "nonprofit_certificate_expiring",
                         variables: variables, path: path, organization: organization)
      end
      profile.update_columns(exemption_reminded_for: profile.exemption_expires_on)
    end
  end
end
