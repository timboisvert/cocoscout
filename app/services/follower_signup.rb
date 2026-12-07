# frozen_string_literal: true

# A list's own sign-up page (newsletters plan, step 8): /follow/<key>, the
# address behind an organization's QR code, the link for its profile, the
# form on its own website, and an email's Follow button. The organization's
# own page is its main list's.
#
# As on the ticket page (TicketPageFollow), the address goes in, one email
# goes out to confirm it, and nobody is a follower until the link in it is
# clicked.
class FollowerSignup
  LINK_LASTS = 7.days
  PURPOSE = "follower-signup"

  class << self
    def list_for(key)
      key.present? ? MailingList.active.find_by(signup_key: key.to_s) : nil
    end

    def url_for(list, **url_options)
      Rails.application.routes.url_helpers.follow_signup_url(key: list.signup_key!, **url_options)
    end

    # Whose list the page says it is: the contractor a list is for, the
    # organization for its main list, and otherwise the list's own name.
    def name_for(list)
      if list.main? then list.organization.name
      elsif list.for_contractor? && list.contractor then list.contractor.name
      else list.name
      end
    end
  end
end
