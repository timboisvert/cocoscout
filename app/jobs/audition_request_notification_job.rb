# frozen_string_literal: true

class AuditionRequestNotificationJob < ApplicationJob
  queue_as :default

  # When someone sends an audition request: a confirmation to them, always,
  # and a notice to the team when the audition's settings ask for one.
  # @param audition_request_id [Integer] The ID of the AuditionRequest
  def perform(audition_request_id)
    audition_request = AuditionRequest.find_by(id: audition_request_id)
    return unless audition_request

    audition_cycle = audition_request.audition_cycle
    return unless audition_cycle

    confirm_to_performer(audition_request, audition_cycle)

    # Check if notifications are enabled for this audition cycle
    return unless audition_cycle.notify_on_submission?

    # The organization's own audition has no production: its owner and
    # managers are who hear of each new audition request.
    production = audition_cycle.production
    organization = audition_cycle.organization
    recipients = production ? find_notifiable_producers(production) : organization.contract_notification_manager_users.to_a
    return if recipients.empty?

    # Send notification to each recipient
    recipients.each do |user|
      next unless user.person.present?

      rendered = ContentTemplateService.render("audition_request_submitted", {
        recipient_name: user.person.first_name || "there",
        requestable_name: audition_request.person&.name || "An applicant",
        production_name: audition_cycle.display_name,
        review_url: Rails.application.routes.url_helpers.manage_audition_url(
          audition_request.audition_cycle, person: audition_request.requestable_id,
          **Rails.application.config.action_mailer.default_url_options
        )
      })

      MessageService.send_direct(
        template_key: "audition_request_submitted", push_body: rendered[:push_body],
        sender: nil,
        recipient_person: user.person,
        subject: rendered[:subject],
        body: rendered[:body],
        production: production,
        organization: organization
      )
    end
  end

  private

  # Audition settings promises it: "A confirmation when they send their
  # audition request". From CocoScout, with no person as its sender.
  def confirm_to_performer(audition_request, audition_cycle)
    person = audition_request.person
    return if person.nil? || person.user.nil? || person.email.blank?

    rendered = ContentTemplateService.render("audition_request_received", {
      recipient_name: ERB::Util.h(person.first_name.presence || person.name),
      audition_name: ERB::Util.h(audition_cycle.display_name),
      organization_name: ERB::Util.h(audition_cycle.owner_name),
      audition_url: Rails.application.routes.url_helpers.my_auditions_url(**Rails.application.config.action_mailer.default_url_options)
    })
    MessageService.send_direct(
      template_key: "audition_request_received", push_body: rendered[:push_body],
      sender: nil, recipient_person: person,
      subject: CGI.unescapeHTML(rendered[:subject].to_s), body: rendered[:body],
      production: audition_cycle.production, organization: audition_cycle.organization, system_generated: true
    )
  rescue ContentTemplateService::TemplateNotFoundError => e
    # Never in the way of the team's notice.
    Rails.logger.error("[AuditionRequestNotificationJob] #{e.message}")
  end

  def find_notifiable_producers(production)
    ProductionNotificationSetting.users_to_notify(production)
  end
end
