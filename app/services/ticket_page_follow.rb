# frozen_string_literal: true

# Following an organization from its ticket page (Newsletters, step 2; Tim,
# 2026-12-06). The address goes in, one email goes out to confirm it, and
# nobody is a follower until the link in it is clicked: that keeps the
# sign-up bots off every list.
#
#   request!   sends the email. Someone who already follows gets one that
#              says so, and the page answers the same either way, so it
#              never tells a stranger whether an address is on a list.
#   confirm!   the link, good for seven days. The follower joins the
#              organization's own followers (its main list), marked as
#              joined from the ticket page. Someone who had stopped
#              following and confirms again follows again.
#
# Only the organization whose page it is gets this follower. The words of
# both emails are seeded templates (FollowerTemplates).
class TicketPageFollow
  LINK_LASTS = 7.days
  PURPOSE = "ticket-page-follow"

  class << self
    def request!(profile, email, urls:)
      email = email.to_s.strip.downcase
      return false unless email.match?(URI::MailTo::EMAIL_REGEXP) && email.length <= 254
      # An address that bounced or complained anywhere is never written to.
      return true if EmailSuppression.suppressed?(email)

      organization = profile.organization
      page_url = urls.tickets_box_office_url(org: profile.slug)
      already = organization.followers.subscribed.find_by(email: email)
      key = already && on_main_list?(already) ? "ticket_page_follow_already" : "ticket_page_follow_confirm"
      AppMailer.with(template_key: key, to: email, variables: {
        organization_name: organization.name, organization_possessive: possessive(organization.name), email: email,
        confirm_url: urls.follow_confirm_url(token: token_for(organization, email)), page_url: page_url
      }).send_template.deliver_later
      true
    end

    # [organization, email] from a link, or nil when it is old or not ours.
    def read(token)
      organization_id, email = verifier.verified(token.to_s, purpose: PURPOSE)
      organization = organization_id && Organization.find_by(id: organization_id)
      organization && email.present? ? [ organization, email ] : nil
    end

    # The link was clicked: the follower exists from here.
    def confirm!(organization, email)
      follower = Follower.for!(organization, email, consented: true)
      return follower if EmailSuppression.suppressed?(follower.email)

      follower.resubscribe! if follower.status == "unsubscribed"
      return follower unless follower.subscribed?

      # Someone new gets the organization's welcome email (FollowerWelcome).
      FollowerWelcome.joining(follower) { MailingList.main_for!(organization).mailing_list_memberships.find_or_create_by!(follower: follower) }
      follower.follower_sources.create!(kind: "page", occurred_at: Time.current) unless follower.follower_sources.exists?(kind: "page")
      follower
    rescue ActiveRecord::RecordNotUnique
      organization.followers.find_by(email: email.to_s.strip.downcase)
    end

    def token_for(organization, email)
      verifier.generate([ organization.id, email ], purpose: PURPOSE, expires_in: LINK_LASTS)
    end

    private

    def on_main_list?(follower)
      follower.mailing_lists.any?(&:main?)
    end

    def verifier = Rails.application.message_verifier(PURPOSE)

    def possessive(name) = name.to_s.end_with?("s") ? "#{name}'" : "#{name}'s"
  end
end
