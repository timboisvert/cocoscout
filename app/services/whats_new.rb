# frozen_string_literal: true

# What's new, as one person sees it. The list and the count on the megaphone
# are the same on both sides of CocoScout, like Messages and Notifications
# (Tim, 2026-12-15: "universal ... you see it or not based on whether you're a
# producer"): everyone has what is for performers, and whoever is on a
# production team has what is for teams too. The one card on Home is its own
# side's (give an audience).
#
# Someone who joined after an item showed sees it in the list and nothing
# more: it was never new to them, so no dot, and no card.
class WhatsNew
  # Who looking marks it for: never the person a superadmin is impersonating.
  def initialize(user, audience: nil, marking: true)
    @user = user
    @audiences = audience ? [ audience ] : self.class.audiences_for(user)
    @marking = marking
  end

  # After this, an item is not new to anyone: someone back after months has a
  # list to read, not a count to clear.
  NEW_FOR = 30.days

  attr_reader :user

  def self.audiences_for(user) = [ "performers", ("production_teams" if user.accessible_organizations.exists?) ].compact

  # The number on the megaphone, asked for on every page. Nil while the list
  # has nothing in it for them, and then there is no megaphone (Tim,
  # 2026-12-15: "until we have at least one item in there, like don't show it").
  def self.unseen_count(user)
    items = WhatsNewItem.for_audience(audiences_for(user)).showing.pluck(:id, :shows_at)
    return if items.empty?

    recent = items.filter_map { |id, shows_at| id if shows_at >= [ user.created_at, NEW_FOR.ago ].max }
    recent.size - (recent.any? ? WhatsNewView.where(user: user, whats_new_item_id: recent).where.not(read_at: nil).count : 0)
  end

  def items = @items ||= WhatsNewItem.for_audience(@audiences).showing.newest_first.with_rich_text_body.to_a

  def any? = items.any?

  # In the list since they joined, and they haven't looked at the list since.
  def new?(item) = item.shows_at >= [ user.created_at, NEW_FOR.ago ].max && !done?(item, :read_at)

  def unopened?(item) = new?(item) && item.opens_anything? && !done?(item, :opened_at)

  # The newest item with a card, while its days last and until they put it
  # away. An older one never takes its place.
  def card
    newest = items.find(&:on_home?)
    newest if newest&.on_home_now? && newest.shows_at >= user.created_at && !done?(newest, :dismissed_at)
  end

  def see!(item) = mark(item, :seen_at)
  def read_all! = mark(items, :seen_at, :read_at)
  def open!(item) = mark(item, :seen_at, :opened_at)
  def dismiss!(item) = mark(item, :seen_at, :dismissed_at)

  # The people an item is for: everyone with an account who has come in, and
  # for production teams whoever is on one.
  def self.people(audience)
    users = User.where(deletion_requested_at: nil).where.not(last_seen_at: nil)
    return users unless audience == "production_teams"

    users.where(id: OrganizationRole.select(:user_id)).or(users.where(id: ProductionPermission.select(:user_id))).or(users.where(id: Organization.select(:owner_id)))
  end

  private

  def view(item) = (@views ||= WhatsNewView.where(user: user, whats_new_item_id: items.map(&:id)).index_by(&:whats_new_item_id))[item.id]

  # Nothing is kept about an item they have never seen, so no view means not done.
  def done?(item, what) = view(item)&.public_send(what).present?

  def mark(items, *whats)
    WhatsNewView.mark!(user, items, *whats) if @marking
  end
end
