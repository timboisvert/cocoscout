# frozen_string_literal: true

# Emails one website form submission to the form's addresses, in one email
# (WebsiteFormTemplates "website_form_submission"): every field the form sent,
# in its order, with replies going to the person who sent it.
class WebsiteFormSubmissionJob < ApplicationJob
  queue_as :default

  def perform(submission_id)
    submission = WebsiteFormSubmission.find_by(id: submission_id)
    return unless submission

    form = submission.website_form
    return if form.recipients.empty?

    rendered = ContentTemplateService.render("website_form_submission", variables_for(submission, form))
    WebsiteFormMailer.submission_email(submission, to: form.recipients.join(", "), subject: rendered[:subject], body_html: rendered[:body]).deliver_now
  end

  private

  def variables_for(submission, form)
    h = ERB::Util
    {
      # A subject line is plain text, never escaped (it would read "&amp;").
      subject: submission.subject.to_s.squish.first(200).presence || form.name,
      form_name: h.h(form.name),
      organization_name: h.h(form.organization.name),
      fields: fields_table(submission),
      reply_to: submission.email.present? ? h.h(submission.email) : "",
      form_url: Rails.application.routes.url_helpers.manage_organization_website_form_url(form.organization, form_id: form.id, **url_options)
    }
  end

  # Names on the left, answers on the right; an answer keeps its line breaks.
  def fields_table(submission)
    h = ERB::Util
    rows = submission.fields.map do |name, value|
      answer = h.h(value).gsub(/\r?\n/, "<br>")
      %(<tr><td style="padding:8px 12px 8px 0;vertical-align:top;color:#6b7280;white-space:nowrap;">#{h.h(WebsiteFormSubmission.label(name))}</td>) +
        %(<td style="padding:8px 0;vertical-align:top;color:#111827;">#{answer}</td></tr>)
    end
    %(<table cellpadding="0" cellspacing="0" style="width:100%;border-collapse:collapse;margin:16px 0;font-size:15px;line-height:1.5;">#{rows.join}</table>)
  end

  def url_options
    Rails.application.config.action_mailer.default_url_options || { host: "localhost", port: 3000 }
  end
end
