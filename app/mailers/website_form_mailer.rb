# frozen_string_literal: true

# A website form submission, forwarded to the form's addresses, from "ORG
# via CocoScout". Replies go to the person who filled it in, when they gave
# an email. The words arrive rendered (WebsiteFormSubmissionJob).
class WebsiteFormMailer < ApplicationMailer
  def submission_email(submission, to:, subject:, body_html:)
    @organization = submission.organization
    headers = { to: to, subject: subject,
                from: email_address_with_name("info@cocoscout.com", "#{@organization.name} via CocoScout") }
    headers[:reply_to] = submission.email if submission.email.present?
    mail(headers) do |format|
      format.html { render html: body_html.html_safe, layout: "mailer" }
    end
  end
end
