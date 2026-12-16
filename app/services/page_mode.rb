# frozen_string_literal: true

# Which side a link was pressed on: "my" or "manage", from the page itself.
#
# The mode a browser remembers (the last_dashboard cookie) can be behind the
# page on the screen: going back, a page Turbo fetched ahead on hover, and a
# second tab all show My's pages while the cookie still says production mode.
# Messages, Notifications, and What's new then opened on the other side (Tim,
# 2026-12-15: "it sends me over to the manage side"). So each page on the
# website says which side it was drawn for (the body's data-mode), and
# page_mode.js sends that along with whatever is pressed on it. Nil on a
# fresh load and in the apps, where the remembered mode answers.
module PageMode
  HEADER = "X-CocoScout-Mode"

  def self.from(request)
    { "my" => "my", "production" => "manage" }[request.headers[HEADER]]
  end
end
