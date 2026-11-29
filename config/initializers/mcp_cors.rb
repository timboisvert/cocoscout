# frozen_string_literal: true

# Lets MCP tools that run in a web page (the MCP Inspector, browser-based
# clients) reach the MCP server and the sign-in's machine endpoints, the way
# MCP's authorization spec expects. None of these use cookies: the MCP server
# takes a bearer token, metadata is public, registration is open, and the
# token endpoint trades a PKCE-protected code. So any origin may call them.
# The sign-in page itself (/oauth/authorize) is a normal page and isn't
# listed.
class McpCors
  PATHS = %w[/.well-known/oauth-authorization-server /.well-known/oauth-protected-resource /oauth/register /oauth/token].freeze
  HEADERS = {
    "access-control-allow-origin" => "*",
    "access-control-allow-methods" => "GET, POST, DELETE, OPTIONS",
    "access-control-allow-headers" => "Authorization, Content-Type, Accept, Mcp-Protocol-Version, Mcp-Session-Id, Last-Event-ID",
    "access-control-expose-headers" => "WWW-Authenticate, Mcp-Session-Id, Mcp-Protocol-Version",
    "access-control-max-age" => "86400"
  }.freeze

  def initialize(app)
    @app = app
  end

  def call(env)
    return @app.call(env) unless covered?(env)
    return [ 204, HEADERS.dup, [] ] if env["REQUEST_METHOD"] == "OPTIONS"

    status, headers, body = @app.call(env)
    HEADERS.each { |name, value| headers[name] = value }
    [ status, headers, body ]
  end

  private

  def covered?(env)
    host = env["HTTP_HOST"].to_s
    host.start_with?("mcp.") || PATHS.include?(env["PATH_INFO"])
  end
end

Rails.application.config.middleware.insert_before 0, McpCors
