# frozen_string_literal: true

# Takes what a visitor wrote (ProfileInquiry) to the performer: a
# notification, pushed to their phone if they have the app, and an email. The
# email goes at once because it may be work, and few performers have opened
# the app (NotificationGroups::EMAILS_TOO); someone with an account can switch
# it off in Account settings, and someone without one has only the email. A
# reply to it goes to the visitor.
class ProfileInquiryDelivery
  TEMPLATE = "profile_inquiry"

  def initialize(inquiry)
    @inquiry = inquiry
    @person = inquiry.person
  end

  def deliver!
    notify if @person.user
    email if NotificationGroups.email?(TEMPLATE, @person)
  end

  private

  def notify
    words = ContentTemplateService.render(TEMPLATE, variables.merge("in_app" => "1"))
    Notifier.deliver_rendered(user: @person.user, category: NotificationGroups.category_for_template(TEMPLATE), kind: TEMPLATE,
                              subject: subject, body: words[:body])
  end

  def email
    AppMailer.with(template_key: TEMPLATE, to: @person.email, reply_to: @inquiry.email, subject: subject,
                   variables: variables.merge("by_email" => "1")).send_template.deliver_later
  end

  # A subject line is plain text, never escaped (it would read "O&#39;Brien").
  def subject = ContentTemplateService.render_subject(TEMPLATE, "sender_name" => @inquiry.name)

  # A stranger typed these, so they are words and never markup.
  def variables
    h = ERB::Util
    { "sender_name" => h.h(@inquiry.name), "sender_email" => h.h(@inquiry.email), "message" => h.h(@inquiry.body).gsub("\n", "<br>") }
  end
end
