# frozen_string_literal: true

require "active_support/core_ext/integer/time"

Rails.application.configure do
  # Settings specified here will take precedence over those in config/application.rb.

  # Code is not reloaded between requests.
  config.enable_reloading = false

  # Eager load code on boot for better performance and memory savings (ignored by Rake tasks).
  config.eager_load = true

  # Full error reports are disabled.
  config.consider_all_requests_local = false

  # Route exceptions through the Rails router to ErrorsController
  config.exceptions_app = self.routes

  # Turn on fragment caching in view templates.
  config.action_controller.perform_caching = true

  # Cache assets for far-future expiry since they are all digest stamped.
  config.public_file_server.headers = { "cache-control" => "public, max-age=#{1.year.to_i}" }

  # Enable serving of images, stylesheets, and JavaScripts from an asset server.
  # config.asset_host = "http://assets.example.com"

  config.active_storage.service = :amazon

  # Assume all access to the app is happening through a SSL-terminating reverse proxy.
  config.assume_ssl = true

  # Force all access to the app over SSL, use Strict-Transport-Security, and use secure cookies.
  config.force_ssl = true

  # Skip http-to-https redirect for the default health check endpoint.
  # config.ssl_options = { redirect: { exclude: ->(request) { request.path == "/up" } } }

  # Log to STDOUT with the current request id as a default log tag.
  config.log_tags = [ :request_id ]
  config.logger   = ActiveSupport::TaggedLogging.logger($stdout)

  # Prevent health checks from clogging up the logs.
  config.silence_healthcheck_path = "/up"

  # Don't log any deprecations.
  config.active_support.report_deprecations = false

  # Replace the default in-process memory cache store with a durable alternative.
  config.cache_store = :solid_cache_store

  # Replace the default in-process and non-durable queuing backend for Active Job.
  config.active_job.queue_adapter = :solid_queue
  config.solid_queue.connects_to = { database: { writing: :queue } }

  # Ignore bad email addresses and do not raise email delivery errors.
  # Set this to true and configure the email server for immediate delivery to raise delivery errors.
  # config.action_mailer.raise_delivery_errors = false

  # Set host to be used by links generated in mailer templates.
  config.action_mailer.delivery_method = :mailgun
  config.action_mailer.mailgun_settings = {
    api_key: ENV["MAILGUN_API_KEY"],
    domain: "cocoscout.com"
  }
  config.action_mailer.default_url_options = { host: "cocoscout.com", protocol: "https" }
  config.action_mailer.default_options = {
    from: "CocoScout <info@cocoscout.com>"
  }

  # Enable locale fallbacks for I18n (makes lookups for any locale fall back to
  # the I18n.default_locale when a translation cannot be found).
  config.i18n.fallbacks = true

  # Do not dump schema after migrations.
  config.active_record.dump_schema_after_migration = false

  # Only use :id for inspections in production.
  config.active_record.attributes_for_inspect = [ :id ]

  # Enable DNS rebinding protection and other `Host` header attacks. Requests
  # with any other Host header (raw ALB/EIP IPs, EC2 rDNS names — scanner
  # traffic) get a 403 instead of the full site. Verified against 5 days of
  # kamal-proxy logs on both web hosts (2026-08-08 → 2026-08-13): all real
  # traffic arrives on these two hostnames (Stripe webhooks on www), and the
  # only other inbound requests were credential scanners and ALB health checks.
  config.hosts = [
    "cocoscout.com",
    "www.cocoscout.com",
    # The API and the MCP server (plan: ~/.claude/plans/cocoscout-api.md).
    "api.cocoscout.com",
    "mcp.cocoscout.com",
    # The sales domain, once there is one (Sales::Settings.host).
    *[ ENV["SALES_HOST"].presence ].compact.flat_map { |host| [ host, "www.#{host}" ] }
  ]

  # Skip host authorization for the health check endpoint — the ALB health
  # checker sends the instance's private 10.0.x.x IP as the Host header.
  config.host_authorization = { exclude: ->(request) { request.path == "/up" } }
end
