# frozen_string_literal: true

# The apps' path configuration (public/hotwire-native/**) says how each page
# opens in the app, and a change to it is how a fix reaches installed apps
# without a new build. Everything in public/ is served to be kept for a year,
# and the iPhone app fetches the file through the phone's ordinary web cache,
# so a phone that had the file kept showing the old rules (found 2026-12-22:
# a production's settings still opened as a sheet after the rule changed).
# These files are served "no-cache" instead: kept, but asked about each time.
class AppRulesFreshness
  PREFIX = "/hotwire-native/"

  def initialize(app)
    @app = app
  end

  def call(env)
    status, headers, body = @app.call(env)
    headers["cache-control"] = "no-cache" if env["PATH_INFO"].to_s.start_with?(PREFIX)
    [ status, headers, body ]
  end
end

Rails.application.config.middleware.insert_before 0, AppRulesFreshness
