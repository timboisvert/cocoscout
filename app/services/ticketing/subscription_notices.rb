# frozen_string_literal: true

module Ticketing
  # A subscriber requested other seats while renewal is open: the
  # organization's owner and managers are notified (a notification, never an
  # email), and it opens the renewal board. The words are the seeded template
  # ticket_subscription_seat_request.
  class SubscriptionNotices
    KIND = "ticket_subscription_seat_request"

    def self.seat_request(subscription)
      organization = subscription.organization
      pass = subscription.renewal_pass
      path = Rails.application.routes.url_helpers.manage_ticket_pass_renewal_board_path(pass, show: "requested")
      ids = organization.organization_roles.where(company_role: "manager").pluck(:user_id) + [ organization.owner_id ]
      User.where(id: ids.compact.uniq).find_each do |user|
        Notifier.deliver(user: user, category: "ticketing_sales", kind: KIND, template_key: KIND, path: path, organization: organization, subject: subscription,
                         variables: { subscriber_name: subscription.buyer_name.presence || subscription.buyer_email.to_s, seats: subscription.seat_labels.to_sentence,
                                      new_pass_name: pass.name, note: subscription.seat_request.to_s, renewal_url: path })
      end
    rescue StandardError => e
      # A notice that can't be sent never undoes the request.
      Rails.logger.error("[SubscriptionNotices] subscription #{subscription.id}: #{e.class}: #{e.message}")
    end

    # Answered, or the subscriber is not renewing: unopened notices go.
    def self.retract(subscription)
      Notification.where(subject: subscription, kind: KIND, read_at: nil).delete_all
    end
  end
end
