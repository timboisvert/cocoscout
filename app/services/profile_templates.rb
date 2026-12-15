# frozen_string_literal: true

# The words a performer gets from their public profile. Seeded as
# ContentTemplates (the PlatformTemplates pattern).
class ProfileTemplates
  TEMPLATES = [
    # Someone used the Contact button on a public profile
    # (ProfileInquiryDelivery): the notification's own page, and the email,
    # which a reply answers. The quote is set apart twice: the email reads its
    # style, and the notification's page, which drops styles, its class.
    { key: "profile_inquiry", name: "Public profile: someone wrote to you", channel: "both",
      subject: "{{sender_name}} wrote to you from your public profile",
      body: %(<p>{{sender_name}} used the Contact button on your public profile:</p>) +
            %(<blockquote class="border-l-4 border-pink-500 pl-4 my-4" style="margin:16px 0;padding:4px 0 4px 16px;border-left:3px solid #f6339a;">{{message}}</blockquote>) +
            %({{#by_email}}<p>Reply to this email to answer {{sender_name}} at {{sender_email}}. Your own email address goes with your reply, and {{sender_name}} can't see it before then.</p>{{/by_email}}) +
            %({{#in_app}}<p>To answer, write to <a href="mailto:{{sender_email}}">{{sender_email}}</a>. {{sender_name}} can't see your email address until you do.</p>{{/in_app}}) +
            %(<p>You can switch off the Contact button in My Profile, under About you.</p>),
      variables: [ { "name" => "sender_name", "description" => "The name the visitor entered" },
                   { "name" => "sender_email", "description" => "The email address the visitor entered" },
                   { "name" => "message", "description" => "What they wrote, with its line breaks" },
                   { "name" => "by_email", "description" => "Set in the email, where a reply answers the visitor" },
                   { "name" => "in_app", "description" => "Set in the notification, where the visitor's address is a link" } ] }
  ].freeze

  def self.ensure!(keys: nil, overwrite: false)
    TEMPLATES.each do |spec|
      next if keys && !keys.include?(spec[:key])

      template = ContentTemplate.find_or_initialize_by(key: spec[:key])
      next if template.persisted? && !overwrite

      template.assign_attributes(name: spec[:name], category: "profile", channel: spec[:channel], template_type: "structured",
                                 active: true, subject: spec[:subject], body: spec[:body], available_variables: spec[:variables])
      template.save!
    end
  end
end
