# frozen_string_literal: true

# What's new, as one person sees it on one side of CocoScout (performers on
# My, production teams in production mode): the list, whether anything in it
# is new to them, and the one card on Home.
#
# Someone who joined after an item showed sees it in the list and nothing
# more: it was never new to them, so no dot, and no card.
class WhatsNew
  # Who looking marks it for: never the person a superadmin is impersonating.
  def initialize(user, audience: "performers", marking: true)
    @user = user
    @audience = audience
    @marking = marking
  end

  attr_reader :user, :audience

  def items = @items ||= WhatsNewItem.for_audience(audience).showing.newest_first.with_rich_text_body.to_a

  def any? = items.any?

  # In the list since they joined, and they haven't looked at the list since.
  def new?(item) = item.shows_at >= user.created_at && !done?(item, :read_at)

  def anything_new? = items.any? { |item| new?(item) }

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
