# frozen_string_literal: true

# The list of launch pages: pages we build by hand for something worth
# showing off, each with a design of its own (Tim, 2026-12-15: "put the page
# out there and then create a what's new that points to it"). An item in
# What's new opens one; superadmin chooses it by its picture.
#
# To add one: a folder in app/views/launch_pages named for its key, and a
# line here. The folder holds
#   show.html.erb        the page itself, the whole width, in any design
#   _thumb.html.erb      the small picture superadmin chooses it by
#   _card.html.erb       the picture on an item's card (about 300px wide)
#   _picture.html.erb    the larger one, for the newest item in the list
# spec/models/launch_page_spec.rb fails when a folder and this list disagree.
#
# Only superadmins can open a page until an item that opens it is showing.
# None is in a menu, on the marketing site, or offered to search engines.
class LaunchPage
  Page = Data.define(:key, :name, :title, :icon) do
    def slug = key.dasherize
    def to_param = slug
    def template = "launch_pages/#{key}/show"
    def partial(which) = "launch_pages/#{key}/#{which}"
    def items = WhatsNewItem.where(opens: "launch_page", launch_page: key)
    # Everyone can open it once an item that opens it is showing.
    def open? = items.showing.exists?
    def open_to?(user) = user&.superadmin? || open?
  end

  # name: what superadmin calls it. title: the browser tab, and the top bar
  # in the apps. icon: its tile in the list, once it isn't the newest.
  ALL = [
    Page.new(key: "public_profiles", name: "Public profiles", title: "Your public profile", icon: "person"),
    Page.new(key: "my_calendar", name: "My calendar", title: "Sync my calendar", icon: "calendar")
  ].freeze

  def self.all = ALL

  def self.find(key) = ALL.find { |page| page.key == key.to_s.underscore }
end
