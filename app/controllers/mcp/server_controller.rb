# frozen_string_literal: true

module Mcp
  # CocoScout's MCP server at mcp.cocoscout.com (plan: ~/.claude/plans/cocoscout-api.md):
  # Claude, ChatGPT, and other tools that support MCP use CocoScout with the
  # organization's key, through the API's own endpoints (Mcp::Tools), so a
  # tool can never do more than its key can.
  #
  # Streamable HTTP, JSON responses only (no server-sent events): POST a
  # JSON-RPC message, get the answer. Without a valid key the answer is 401
  # with where to sign in (the protected-resource metadata), which is how
  # claude.ai and ChatGPT find the sign-in (OauthController).
  class ServerController < ActionController::API
    include ActionController::HttpAuthentication::Token::ControllerMethods

    PROTOCOL_VERSIONS = %w[2025-06-18 2025-03-26 2024-11-05].freeze

    def resource_metadata
      render json: { resource: request.base_url, authorization_servers: [ OauthController.main_base_url(request) ],
                     scopes_supported: %w[read write], bearer_methods_supported: [ "header" ],
                     resource_documentation: "#{OauthController.main_base_url(request)}/developers/mcp" }
    end

    def handle
      key = ApiKey.authenticate(ActionController::HttpAuthentication::Token.token_and_options(request)&.first)
      return unauthorized unless key

      key.touch_used!(request.remote_ip) # "Used 2 minutes ago" in Integrations
      message = JSON.parse(request.raw_post)
      return render(json: message.map { |m| answer(m, key) }.compact) if message.is_a?(Array)

      reply = answer(message, key)
      reply ? render(json: reply) : head(:accepted)
    rescue JSON::ParserError
      render json: rpc_error(nil, -32_700, "That isn't JSON."), status: :bad_request
    end

    def not_allowed
      head :method_not_allowed
    end

    def not_found
      render json: { error: "This is CocoScout's MCP server. Add https://mcp.cocoscout.com to your tool's settings." }, status: :not_found
    end

    private

    def answer(message, key)
      id = message["id"]
      method = message["method"].to_s
      return nil if id.nil? && method.start_with?("notifications/")

      result = case method
      when "initialize" then initialize_result(message.dig("params", "protocolVersion"), key)
      when "ping" then {}
      when "tools/list" then { tools: Mcp::Tools.definitions(key) }
      when "tools/call" then Mcp::Tools.call(key, message.dig("params", "name").to_s, message.dig("params", "arguments") || {}, host: request.host)
      else return rpc_error(id, -32_601, "CocoScout's MCP server doesn't do #{method}.")
      end
      { jsonrpc: "2.0", id: id, result: result }
    rescue Mcp::Tools::UnknownTool => e
      rpc_error(id, -32_602, e.message)
    end

    def initialize_result(requested, key)
      {
        protocolVersion: PROTOCOL_VERSIONS.include?(requested) ? requested : PROTOCOL_VERSIONS.first,
        capabilities: { tools: { listChanged: false } },
        serverInfo: { name: "CocoScout", version: "1.0" },
        instructions: "CocoScout runs #{key.organization.name}'s box office, courses, and mailing lists. Times are in #{key.organization.time_zone}. " \
                      "Money is in cents. Buyers always pay on CocoScout's own checkout page, so to sell a ticket, make a checkout link and give it to the buyer. " \
                      "Refunds, moving tickets, and moving or canceling dates happen in CocoScout itself."
      }
    end

    def rpc_error(id, code, message)
      { jsonrpc: "2.0", id: id, error: { code: code, message: message } }
    end

    def unauthorized
      response.headers["WWW-Authenticate"] =
        %(Bearer realm="CocoScout", resource_metadata="#{request.base_url}/.well-known/oauth-protected-resource")
      render json: { error: "Sign in to CocoScout to connect this tool." }, status: :unauthorized
    end
  end
end
