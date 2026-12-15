# frozen_string_literal: true

# What's new's first items: what performers have had for a while, in the list
# with no card and no notification, and the public profile as a draft for its
# launch. All of it can be changed or deleted in superadmin.
class AddFirstWhatsNewItems < ActiveRecord::Migration[8.1]
  ZONE = "Central Time (US & Canada)"

  def up
    return if WhatsNewItem.exists?

    at = ->(month, day) { ActiveSupport::TimeZone[ZONE].local(2026, month, day, 12) }
    [
      { title: "CocoScout on Android", body: "Everything on the website, plus notifications on your phone.",
        opens: "place", place: "app_page", button_text: "Get the app", icon: "phone", on_home: false, shows_at: at.call(10, 20) },
      { title: "CocoScout on iPhone", body: "Know the moment you're cast, a show changes, or someone writes to you.",
        opens: "place", place: "app_page", button_text: "Get the app", icon: "phone", on_home: false, shows_at: at.call(10, 28) },
      { title: "Sign in with a code", body: "Enter your email address, and we send you a six-digit code. There is no password to remember.",
        opens: "nothing", icon: "key", on_home: false, shows_at: at.call(11, 22) },
      { title: "Your shows on your own calendar", body: "Every show, rehearsal, and shift in CocoScout can show up in the calendar on your phone, and stay right when something moves.",
        opens: "launch_page", launch_page: "my_calendar", button_text: "See how it works", icon: "calendar", on_home: false, shows_at: at.call(12, 10) },
      { title: "Performers on CocoScout get a free profile page", body: "Headshots, reel, credits, résumé, and upcoming shows, at {{their address}}. It comes with your account.",
        opens: "launch_page", launch_page: "public_profiles", button_text: "See how it works", second_button_text: "Open My Profile", second_place: "my_profile", icon: "person" }
    ].each { |item| WhatsNewItem.create!(item) }
  end

  def down
    WhatsNewItem.destroy_all
  end
end
