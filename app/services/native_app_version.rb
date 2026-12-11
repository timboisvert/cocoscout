# frozen_string_literal: true

# Which app build is asking, from its user agent. V1.1 builds put
# "CocoScout/1.1 (12; nav 2)" ahead of Hotwire Native's own user agent
# (AppConfig on iOS and Android); V1 builds put nothing there. Builds whose
# Coco menu button sits in the top bar (Tim, 2026-11-09) add "CocoMenu/bar"
# after it: "CocoScout/1.1.4 (9; nav 2) CocoMenu/bar". After, not inside, so
# a server without this still reads the build's navigation generation.
#
# The navigation generation is what matters, not the version number: Tap to
# Pay builds can carry a higher version (Android's is already 1.2) while still
# drawing V1's navigation. Generation 1 is every V1 install. Generation 2 is
# production mode in the app, the universal Messages and Notifications icons,
# and its own page rules (public/hotwire-native/nav-2). Nothing for
# generation 2 may reach a generation-1 phone.
module NativeAppVersion
  PATTERN = %r{CocoScout/(?<version>[\w.]+) \((?<build>\w+); nav (?<nav>\d+)\)}

  module_function

  # The navigation generation: 1 for a V1 build, nil outside the app.
  def nav(user_agent)
    ua = user_agent.to_s
    return nil unless ua.include?("Turbo Native") || ua.include?("Hotwire Native")

    match = PATTERN.match(ua)
    match ? match[:nav].to_i : 1
  end

  def version(user_agent)
    PATTERN.match(user_agent.to_s)&.[](:version)
  end

  # Where the build draws its Coco menu button: in the top bar, beside the
  # back arrow, for builds that say so. Every earlier install floats it over
  # the page's bottom right corner.
  def menu_in_bar?(user_agent)
    user_agent.to_s.include?("CocoMenu/bar")
  end

  # Builds with the app's own sign-in screens (sign-in plan phase 3) say
  # "CocoAuth/1": they post to App::SignInController and show their own
  # Welcome when signed out.
  def native_sign_in?(user_agent)
    user_agent.to_s.include?("CocoAuth/1")
  end

  # Builds whose door scanner beeps with the phone on silent and takes the
  # door page's Sound switch say "CocoDoorSound/1" (Tim, 2026-11-27). Earlier
  # installs beep only off silent and always, so the switch isn't offered
  # there. Everywhere on the web the page makes the beep itself.
  def door_sound?(user_agent)
    nav(user_agent).nil? || user_agent.to_s.include?("CocoDoorSound/1")
  end

  # Working the door with no connection (door_controller.js): the page
  # keeps the guest list on the phone, works from it when the connection
  # drops, and sends what it did once it is back. On for every browser. An
  # app build says "CocoDoorSaved/1" once it keeps the page and its saved
  # lists and opens them with no connection; installs before that keep the
  # page as it was.
  def door_saved_list?(user_agent)
    nav(user_agent).nil? || user_agent.to_s.include?("CocoDoorSaved/1")
  end

  # The iPhone app running on an iPad (it does from 1.5). An iPad's web view
  # says it is a Mac, so the app says "CocoDevice/iPad" itself.
  def ipad?(user_agent)
    user_agent.to_s.include?("CocoDevice/iPad")
  end

  # A page's Section row opens the phone's own menu in the app
  # (bridge/sections_controller.js). iPhone builds before "CocoSections/2"
  # could leave that menu's button behind in the web view, where it opened a
  # contract's sections from Ticketing, Settle up and whatever came after
  # (Tim, 2026-11-28), so they get the page's sheet, as a phone's browser
  # does. Android never had the button: its page takes the tap.
  def sections_menu?(user_agent)
    ua = user_agent.to_s
    nav(ua).nil? || ua.include?("Android") || ua.include?("CocoSections/2")
  end

  # Production mode and the generation-2 menu: everywhere on the web, and in
  # app builds that draw it.
  def production_mode?(user_agent)
    generation = nav(user_agent)
    generation.nil? || generation >= 2
  end
end
