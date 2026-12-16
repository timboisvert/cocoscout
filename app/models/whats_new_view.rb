# frozen_string_literal: true

# What one person has done with one What's new item.
#   seen_at       it was on their screen: the card on Home, or the list
#   read_at       they looked at the list while it was there (clears the dot)
#   opened_at     they pressed one of its buttons
#   dismissed_at  they put its card away
class WhatsNewView < ApplicationRecord
  belongs_to :whats_new_item
  belongs_to :user

  # Marks the first time of each; a second time changes nothing.
  def self.mark!(user, items, *whats)
    now = Time.current
    rows = Array(items).map { |item| { whats_new_item_id: item.id, user_id: user.id, created_at: now, updated_at: now }.merge(whats.index_with(now)) }
    return if rows.empty?

    upsert_all(rows, unique_by: %i[whats_new_item_id user_id],
                     on_duplicate: Arel.sql((whats.map { |what| "#{what} = COALESCE(whats_new_views.#{what}, EXCLUDED.#{what})" } + [ "updated_at = EXCLUDED.updated_at" ]).join(", ")))
  end
end
