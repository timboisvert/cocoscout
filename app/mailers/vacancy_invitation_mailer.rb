# frozen_string_literal: true

class VacancyInvitationMailer < ApplicationMailer
  # Several acts one person gave up go out as one invitation for all of them
  # (Tim, 2026-12-12): vacancies are the acts it covers, and template_key
  # says whether different people may take different ones
  # ("vacancy_invitation_several") or one person takes all of them
  # ("vacancy_invitation_together"). The claim link opens every one.
  INVITE_KEYS = %w[vacancy_invitation vacancy_invitation_several vacancy_invitation_together].freeze

  def invitation_email(invitation, email_batch_id: nil, vacancies: nil, template_key: "vacancy_invitation")
    @invitation = invitation
    @vacancy = invitation.role_vacancy
    @role = @vacancy.role
    @show = @vacancy.show
    @production = @show.production
    @person = invitation.person
    @claim_url = claim_vacancy_url(invitation.token)
    @email_batch_id = email_batch_id
    @vacancies = Array(vacancies).presence
    # One spot's invitation follows what can take it (any act, or a kind)
    @template_key = INVITE_KEYS.include?(template_key) && @vacancies ? template_key : Replacement.new(invitation.role_vacancy).template_key

    rendered = ContentTemplateService.render(@template_key, build_template_vars)

    @subject = invitation.email_subject.presence || rendered[:subject]
    # The manager's edited draft, when the vacancy page stored one (it used to
    # be ignored: only the subject was honoured). The page can't know the
    # claim link or the recipient, so those tokens are filled in here.
    @body = invitation.email_body.present? ? ContentTemplate.interpolate(invitation.email_body, build_template_vars) : rendered[:body]

    headers["X-Email-Batch-ID"] = email_batch_id.to_s if email_batch_id.present?

    # Also send in-app message since vacancy_invitation is channel "both".
    # Its subject is the email's, the manager's edited one included.
    send_in_app_message(rendered.merge(subject: @subject, body: @body))

    mail(to: @person.email, subject: @subject) do |format|
      format.html { render html: @body.html_safe, layout: "mailer" }
    end
  end

  private

  def build_template_vars
    shows = if @show.linked? && @show.event_linkage.shows.count > 1
              @show.event_linkage.shows.order(:date_and_time).to_a
    else
              [ @show ]
    end

    shows_text = shows.map do |s|
      "#{s.date_and_time.strftime("%A, %B %d at %l:%M %p").strip} - #{s.display_name}"
    end.join("<br>")

    several = @vacancies ? { how_many: RoleVacancy.how_many(@show, @vacancies), names: RoleVacancy.names(@show, @vacancies) } : {}

    {
      role_name: @role.name,
      production_name: @production.name,
      claim_url: @claim_url,
      shows_list: shows_text,
      show_date: @show.date_and_time.strftime("%B %-d at %-I:%M %p"),
      spot_date: @show.date_and_time.strftime("%A, %B %-d, at %-l:%M %p"),
      spot: Replacement.new(@invitation.role_vacancy).spot_words,
      event_name: @show.display_name,
      show_name: @show.display_name,
      show_info: "#{@show.date_and_time.strftime("%A, %B %d at %l:%M %p").strip} - #{@show.display_name}",
      recipient_name: @person.name&.split&.first || "there"
    }.merge(several)
  end

  def send_in_app_message(rendered)
    return unless @person.present? && @person.user.present?

    # An automated notice: no personal sender, ever. It shows as the
    # production, and replies go to the production team. (It used to borrow
    # whichever org member came back first, so cast saw it "from" a random
    # person and their replies landed in that person's inbox.)
    MessageService.send_direct(
      template_key: @template_key, push_body: rendered[:push_body],
      sender: nil,
      recipient_person: @person,
      subject: rendered[:subject],
      body: rendered[:body],
      production: @production,
      organization: @production.organization,
      system_generated: true
    )
  rescue => e
    Rails.logger.error("Failed to send vacancy invitation message: #{e.message}")
  end

  def find_email_batch_id
    @email_batch_id
  end
end
