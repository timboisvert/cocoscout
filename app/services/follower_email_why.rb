# frozen_string_literal: true

# The one line at the foot of a newsletter that says why this person gets it
# (Newsletters, step 3), from how they joined (FollowerSource). The way they
# chose themselves comes first, the earliest of those; someone only ever
# added by the organization is told so.
class FollowerEmailWhy
  CHOSE = NewsletterGuards::CHOSE_KINDS

  def self.source(follower)
    sources = follower.follower_sources.sort_by(&:occurred_at)
    sources.find { |source| CHOSE.include?(source.kind) } || sources.first
  end

  # [template key, extra variables]
  def self.template(source)
    case source&.kind
    when "checkout" then [ "follower_email_footer_checkout", {} ]
    when "shared"
      seller = source.mailing_list&.source_list&.organization&.name
      seller ? [ "follower_email_footer_shared", { seller_name: seller } ] : [ "follower_email_footer", {} ]
    when "course" then [ "follower_email_footer_course", {} ]
    when "page" then [ "follower_email_footer_page", {} ]
    when "signup" then [ "follower_email_footer_signup", {} ]
    when nil then [ "follower_email_footer", {} ]
    else [ "follower_email_footer_added", {} ]
    end
  end
end
