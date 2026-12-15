# frozen_string_literal: true

require "ipaddr"

# Rate limiting. Added after a Tor-exit crawler saturated a web host's Puma
# workers (slow image-variant requests + /signup POSTs) and wedged it into 30s
# proxy 504s for real users — with CPU flat, so no alarm fired. These throttles
# cap what any single IP can consume; legit users never come near them.
class Rack::Attack
  # Never throttle the load balancer's health checks or in-VPC traffic.
  safelist("health-checks-and-vpc") do |req|
    req.path == "/up" || req.ip.to_s.start_with?("10.")
  end

  # General per-IP ceiling on dynamic requests. Assets are cheap and cached —
  # leave them out so a busy page load doesn't eat the budget. Active Storage
  # is excluded too: it has its own dedicated throttle below, and counting
  # variants here double-charged them at a tighter effective rate — a manager
  # browsing a few headshot-heavy pages burned the whole 5-minute budget on
  # images and then 429'd on plain page loads.
  throttle("req/ip", limit: 300, period: 5.minutes) do |req|
    req.ip unless req.path.start_with?("/assets", "/rails/active_storage") || api_host?(req)
  end

  # The API and the MCP server (plan: ~/.claude/plans/cocoscout-api.md) are
  # counted per key: 120 requests a minute, 30 of them writes. A server
  # syncing for a busy organization uses a sliver of that. The per-address
  # ceiling here only catches floods without a key.
  def self.api_host?(req)
    req.host.to_s.start_with?("api.", "mcp.")
  end

  def self.api_key_bucket(req)
    token = req.get_header("HTTP_AUTHORIZATION").to_s[/\ABearer\s+(\S+)/i, 1]
    token.present? ? OpenSSL::Digest::SHA256.hexdigest(token)[0, 24] : nil
  end

  throttle("api/key", limit: 120, period: 1.minute) do |req|
    api_key_bucket(req) if api_host?(req)
  end
  throttle("api/key/writes", limit: 30, period: 1.minute) do |req|
    api_key_bucket(req) if req.host.to_s.start_with?("api.") && !req.get? && !req.head?
  end
  throttle("api/ip", limit: 600, period: 1.minute) do |req|
    req.ip if api_host?(req)
  end

  # Auth endpoints: brute-force and bot-signup protection. The iOS app's
  # sign-in checks a password just the same.
  throttle("auth/ip", limit: 10, period: 1.minute) do |req|
    req.ip if req.post? && [ "/signin", "/signup", "/api/v1/sessions", "/auth/continue", "/app/sign_in/identify",
                             "/app/sign_in/password", "/app/sign_in/code", "/app/sign_in/connect" ].include?(req.path)
  end

  # Continue with Apple or Google: each start leaves for the provider, so a
  # person only makes a few (SignIn::ProvidersController).
  throttle("auth/providers/ip", limit: 20, period: 1.minute) do |req|
    # Not passkeys: /signin fetches their options on every visit, and a
    # passkey can't be guessed (SignIn::PasskeysController limits itself).
    req.ip if req.path.start_with?("/auth/") && !req.path.start_with?("/auth/passkey")
  end

  # The organization join link (/join/:token) checks an existing account's
  # password too. It's counted per email, not per address: a whole cast
  # joining together on the venue's Wi-Fi shares one address, but nobody
  # honestly tries one email's password ten times in 15 minutes (Tim,
  # 2026-10-12).
  throttle("join/email", limit: 10, period: 15.minutes) do |req|
    req.params["email"].to_s.downcase.strip.presence if req.post? && req.path.start_with?("/join/")
  end

  # Address ranges that may not touch the auth forms at all. Added 2026-08-18
  # after an account-creation script on an IBM Cloud proxy pool (30 addresses,
  # all in 169.58.0.0/16, rotating decade-old user agents) created ~85 fake
  # accounts in a day while staying under every per-IP limit. Nothing legit
  # signs in from cloud egress ranges; a mistake here shows as a 403 on
  # /signup, not a silent failure.
  AUTH_BLOCKED_RANGES = %w[169.58.0.0/16].map { |cidr| IPAddr.new(cidr) }.freeze
  AUTH_PATHS = [ "/signin", "/signup", "/auth/continue", "/app/sign_in/identify", "/app/sign_in/create" ].freeze

  blocklist("auth/blocked-ranges") do |req|
    next false unless req.post? && AUTH_PATHS.include?(req.path)

    ip = begin
      IPAddr.new(req.ip.to_s)
    rescue IPAddr::Error
      nil
    end
    ip && AUTH_BLOCKED_RANGES.any? { |range| range.include?(ip) }
  end

  # The same script from a pool in some other range would still be capped:
  # signups are counted per /16 (per /48 for IPv6), not per address, and no
  # honest neighborhood of the internet creates ten CocoScout accounts an hour.
  # An account is created by the sign-in screen's last step (step=create), or
  # the same step after Apple or Google.
  throttle("signup/net", limit: 10, period: 1.hour) do |req|
    next unless req.post? && ((%w[/signin /auth/continue].include?(req.path) && req.params["step"] == "create") ||
                              req.path == "/app/sign_in/create")

    begin
      addr = IPAddr.new(req.ip.to_s)
      addr.mask(addr.ipv6? ? 48 : 16).to_s
    rescue IPAddr::Error
      nil
    end
  end

  # Ticket checkouts: starting one holds seats, and paying creates a Stripe
  # PaymentIntent — both are what card-testing bots and seat hoarders hammer.
  throttle("tickets/checkout/ip", limit: 10, period: 1.minute) do |req|
    req.ip if req.post? && req.path.start_with?("/tickets/") && req.path.match?(%r{/(checkout|pay)\z})
  end
  throttle("tickets/pay/ip", limit: 20, period: 1.hour) do |req|
    req.ip if req.post? && req.path.start_with?("/tickets/checkout/") && req.path.end_with?("/pay")
  end

  # Website forms (WebsiteFormPostsController): a person sends a booking
  # inquiry once or twice; a script sends hundreds. Each one is an email.
  # The forms post to /f/<key> (they were at /forms/<token> for a day).
  throttle("website_forms/ip", limit: 5, period: 1.minute) do |req|
    req.ip if req.post? && req.path.start_with?("/f/")
  end
  throttle("website_forms/ip/day", limit: 30, period: 1.day) do |req|
    req.ip if req.post? && req.path.start_with?("/f/")
  end

  # The Contact button on a performer's public profile
  # (ProfileInquiriesController): each one is an email to a performer, and a
  # script could write to every performer in turn.
  throttle("profile_inquiries/ip/day", limit: 40, period: 1.day) do |req|
    req.ip if req.post? && req.path.match?(%r{\A/[a-z0-9-]+/contact/?\z})
  end

  # Gift certificate codes: a few tries is a typo, more is a guesser (Tim,
  # 2026-10-30). These cap every try per address; the controller also counts
  # the misses themselves and makes a guesser wait an hour after a handful.
  throttle("tickets/gift/ip", limit: 6, period: 1.minute) do |req|
    req.ip if req.post? && req.path.start_with?("/tickets/checkout/") && req.path.end_with?("/gift-certificate")
  end
  throttle("tickets/gift/ip/hour", limit: 20, period: 1.hour) do |req|
    req.ip if req.post? && req.path.start_with?("/tickets/checkout/") && req.path.end_with?("/gift-certificate")
  end

  # A visual asset request's no-login page (AssetRequest): files and words
  # from anyone holding the link. A designer adding a dozen files and typing
  # a description stays well under this; a script hammering a link doesn't.
  throttle("asset_uploads/ip", limit: 120, period: 10.minutes) do |req|
    req.ip if (req.post? || req.patch?) && req.path.start_with?("/upload/")
  end
  # Guessing at links: a few wrong addresses is a typo.
  throttle("asset_links/ip", limit: 60, period: 10.minutes) do |req|
    req.ip if req.get? && req.path.start_with?("/upload/")
  end

  # Active Storage variants are expensive (image processing / S3 fetch) — the
  # exact resource the crawler used to tie up every worker thread. The ceiling
  # must clear a real page load on a cold cache: headshot-heavy manage pages
  # (talent pools, casting) request one variant per person, so a manager
  # browsing a big roster on their phone can fire 150+ blob requests in under
  # a minute. At 120 those came back 429 — broken images.
  throttle("blobs/ip", limit: 300, period: 1.minute) do |req|
    req.ip if req.path.start_with?("/rails/active_storage")
  end

  self.throttled_responder = lambda do |request|
    matched = request.env["rack.attack.matched"].to_s
    if matched.start_with?("api/")
      data = request.env["rack.attack.match_data"] || {}
      period = data[:period].to_i.nonzero? || 60
      retry_after = (period - (data[:epoch_time].to_i % period)).to_s
      body = { error: { type: "slow_down", message: "Over #{data[:limit]} requests a minute for this key. Try again in #{retry_after} seconds." } }.to_json
      next [ 429, { "Content-Type" => "application/json", "Retry-After" => retry_after, "RateLimit-Limit" => data[:limit].to_s,
                    "RateLimit-Remaining" => "0", "RateLimit-Reset" => retry_after }, [ body ] ]
    end

    [ 429, { "Content-Type" => "text/plain" }, [ "Too many requests. Slow down and try again shortly.\n" ] ]
  end
end

# Don't interfere with the test suite's rapid-fire requests.
Rack::Attack.enabled = !Rails.env.test?

# Counter store: Redis, shared across Puma workers and both web hosts, so the
# limits mean what they say. Set after boot because initializers load
# alphabetically and the REDIS constant is defined in redis.rb, which loads
# AFTER this file ("rack_attack" < "redis"). Falls back to an in-process store
# (per-worker counters — looser, but still protective) when Redis isn't around.
Rails.application.config.after_initialize do
  Rack::Attack.cache.store =
    if defined?(REDIS) && REDIS
      ActiveSupport::Cache::RedisCacheStore.new(redis: REDIS)
    else
      ActiveSupport::Cache::MemoryStore.new
    end
end
