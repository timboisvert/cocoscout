# frozen_string_literal: true

# The one notification an item can send, to everyone it is for, when it
# starts showing. Run at that time (Superadmin::WhatsNewController). An item
# whose date changed since, or that was taken down, sends nothing; one that
# stops partway carries on with whoever is left.
class WhatsNewNotifyJob < ApplicationJob
  queue_as :default

  def perform(item_id, shows_at)
    item = WhatsNewItem.find_by(id: item_id)
    return unless item&.notify? && item.showing? && item.notified_at.nil? && item.shows_at.to_i == shows_at.to_i

    told = Notification.where(kind: "whats_new", subject: item).select(:user_id)
    WhatsNew.people(item.audience).where.not(id: told).find_each do |user|
      Notifier.deliver(user: user, category: "whats_new", kind: "whats_new", template_key: nil, title: item.title, subject: item,
                       path: Rails.application.routes.url_helpers.open_whats_new_path(item))
    end
    item.update_column(:notified_at, Time.current)
  end
end
