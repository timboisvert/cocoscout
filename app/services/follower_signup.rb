# frozen_string_literal: true

# A list's own sign-up page (newsletters plan, step 8): cocoscout.com/m/K7M2P,
# the address behind an organization's QR code, the link for its profile, the
# form on its own website, and an email's Follow button. The organization's
# own page is its main list's. The key is the list's short code, one of
# ShortKeyService's (Tim, 2026-12-07); the addresses handed out before that,
# /follow/<ten characters>, go on to the new one (moved_list_for).
#
# As on the ticket page (TicketPageFollow), the address goes in, one email
# goes out to confirm it, and nobody is a follower until the link in it is
# clicked: that keeps the sign-up bots off every list.
#
#   request!   sends the email. Someone already on the list gets one that
#              says so, and the page answers the same either way, so it
#              never tells a stranger whether an address is on a list.
#   confirm!   the link, good for seven days. The follower joins that list
#              (and only that list), marked as joined from the sign-up
#              page. Someone who had unsubscribed and confirms again
#              follows again.
#
# The words of both emails and both page states are seeded templates
# (FollowerTemplates).
class FollowerSignup
  LINK_LASTS = 7.days
  PURPOSE = "follower-signup"

  class << self
    # The list a sign-up page is for. A list that is archived has no page.
    def list_for(code)
      code.present? ? MailingList.active.find_by(short_code: code.to_s.upcase) : nil
    end

    # The list an address from before the short codes was for: its old key.
    def moved_list_for(key)
      key.present? ? MailingList.active.find_by(signup_key: key.to_s) : nil
    end

    def offered?(list) = !list.archived?

    def url_for(list, **url_options)
      Rails.application.routes.url_helpers.mailing_list_signup_url(code: list.short_code!, **url_options)
    end

    # Whose list the page says it is: the contractor a list is for, the
    # organization for its main list, and otherwise the list's own name.
    def name_for(list)
      if list.main? then list.organization.name
      elsif list.for_contractor? && list.contractor then list.contractor_display_name
      else list.name
      end
    end

    def request!(list, email, name: nil, urls:)
      email = email.to_s.strip.downcase
      return false unless email.match?(URI::MailTo::EMAIL_REGEXP) && email.length <= 254
      # An address that bounced or complained anywhere is never written to.
      return true if EmailSuppression.suppressed?(email)

      organization = list.organization
      already = organization.followers.subscribed.find_by(email: email)
      on_list = already && list.mailing_list_memberships.exists?(follower_id: already.id)
      AppMailer.with(template_key: on_list ? "follower_signup_already" : "follower_signup_confirm", to: email, variables: {
        organization_name: organization.name, list_name: name_for(list), email: email,
        confirm_url: urls.follow_signup_confirm_url(token: token_for(list, email, name: name)), page_url: urls.mailing_list_signup_url(code: list.short_code!)
      }).send_template.deliver_later
      true
    end

    # [list, email, name] from a link, or nil when it is old, not ours, or
    # for a list that no longer has a page.
    def read(token)
      list_id, email, name = verifier.verified(token.to_s, purpose: PURPOSE)
      list = list_id && MailingList.find_by(id: list_id)
      list && offered?(list) && email.present? ? [ list, email, name.presence ] : nil
    end

    # The link was clicked: the follower exists, and is on the list, from here.
    def confirm!(list, email, name: nil)
      organization = list.organization
      follower = Follower.for!(organization, email, name: name, consented: true)
      return follower if EmailSuppression.suppressed?(follower.email)

      follower.resubscribe! if follower.status == "unsubscribed"
      return follower unless follower.subscribed?

      FollowerWelcome.joining(follower) { list.mailing_list_memberships.find_or_create_by!(follower: follower) }
      unless follower.follower_sources.exists?(kind: "signup", mailing_list_id: list.id)
        follower.follower_sources.create!(kind: "signup", mailing_list: list, occurred_at: Time.current)
      end
      follower
    rescue ActiveRecord::RecordNotUnique
      organization.followers.find_by(email: email.to_s.strip.downcase)
    end

    def token_for(list, email, name: nil)
      verifier.generate([ list.id, email, name.to_s.squish.first(80) ], purpose: PURPOSE, expires_in: LINK_LASTS)
    end

    # The form an organization puts on its own website: plain HTML that
    # posts to the list's page, where the same confirming email goes out.
    def form_snippet(url)
      <<~HTML
        <form action="#{url}" method="post">
          <input type="text" name="website" style="display:none" tabindex="-1" autocomplete="off">

          <label>First name <input type="text" name="name" autocomplete="given-name"></label>
          <label>Email <input type="email" name="email" required autocomplete="email"></label>
          <button type="submit">Sign up</button>
        </form>
      HTML
    end

    private

    def verifier = Rails.application.message_verifier(PURPOSE)
  end
end
