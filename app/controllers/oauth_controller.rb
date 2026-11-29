# frozen_string_literal: true

# Signing a tool like Claude or ChatGPT in to CocoScout's MCP server
# (plan: ~/.claude/plans/cocoscout-api.md). OAuth 2.1 for public clients,
# the way MCP's authorization spec asks for it:
#
#   - mcp.cocoscout.com/.well-known/oauth-protected-resource names this
#     site as the authorization server (Mcp::ServerController);
#   - /.well-known/oauth-authorization-server describes it (RFC 8414);
#   - POST /oauth/register lets a tool register itself (RFC 7591);
#   - /oauth/authorize is a CocoScout page: sign in, choose the organization
#     and what the tool may do, Connect;
#   - POST /oauth/token trades the code (with its PKCE verifier) for tokens,
#     and a refresh token for new ones.
#
# What a tool gets is an ApiKey of kind "connection", listed (and
# disconnected) in Organization settings → Integrations. It's always the
# organization's access, never a performer's.
class OauthController < ApplicationController
  allow_unauthenticated_access only: %i[metadata register token]
  skip_forgery_protection only: %i[register token]
  # The Allow page opens in a popup from Claude or ChatGPT: just the page,
  # like sign-in, without the My sidebar around it.
  skip_before_action :show_my_sidebar
  before_action :load_authorization_request, only: %i[authorize approve]

  # GET /.well-known/oauth-authorization-server
  def metadata
    base = OauthController.main_base_url(request)
    render json: {
      issuer: base,
      authorization_endpoint: "#{base}/oauth/authorize",
      token_endpoint: "#{base}/oauth/token",
      registration_endpoint: "#{base}/oauth/register",
      response_types_supported: [ "code" ],
      grant_types_supported: %w[authorization_code refresh_token],
      code_challenge_methods_supported: [ "S256" ],
      token_endpoint_auth_methods_supported: [ "none" ],
      scopes_supported: %w[read write],
      service_documentation: "#{base}/developers/mcp"
    }
  end

  # POST /oauth/register { client_name, redirect_uris }
  def register
    payload = JSON.parse(request.raw_post.presence || "{}")
    client = OauthClient.create!(name: payload["client_name"].to_s.squish.truncate(80).presence || "A connected tool",
                                 redirect_uris: Array(payload["redirect_uris"]).map(&:to_s))
    render json: { client_id: client.uid, client_name: client.name, redirect_uris: client.redirect_uris,
                   token_endpoint_auth_method: "none", grant_types: %w[authorization_code refresh_token], response_types: [ "code" ] },
           status: :created
  rescue JSON::ParserError
    render json: { error: "invalid_client_metadata", error_description: "The body must be JSON." }, status: :bad_request
  rescue ActiveRecord::RecordInvalid => e
    render json: { error: "invalid_redirect_uri", error_description: e.record.errors.full_messages.to_sentence }, status: :bad_request
  end

  # GET /oauth/authorize: the consent page (sign in first).
  def authorize
    @organizations = organizations_for(Current.user)
  end

  # POST /oauth/authorize: Connect, or Don't connect.
  def approve
    return redirect_to(redirect_with(error: "access_denied"), allow_other_host: true) if params[:decision] == "deny"

    organization = organizations_for(Current.user).find { |o| o.id == params[:organization_id].to_i }
    unless organization
      @organizations = organizations_for(Current.user)
      flash.now[:alert] = "Choose an organization on Pro that you manage."
      return render(:authorize, status: :unprocessable_content)
    end

    _grant, code = OauthGrant.start!(client: @client, user: Current.user, organization: organization,
                                     access: params[:access].presence_in(ApiKey::ACCESS) || "read",
                                     code_challenge: params[:code_challenge], redirect_uri: params[:redirect_uri], resource: params[:resource])
    redirect_to redirect_with(code: code), allow_other_host: true
  end

  # POST /oauth/token
  def token
    case params[:grant_type]
    when "authorization_code" then exchange_code
    when "refresh_token" then refresh
    else token_error("unsupported_grant_type", "grant_type must be authorization_code or refresh_token.")
    end
  end

  # This site's own address, also when asked on mcp. or api.
  def self.main_base_url(request)
    host = request.host.to_s.sub(/\A(mcp|api)\./, "")
    port = [ 80, 443 ].include?(request.port) ? "" : ":#{request.port}"
    "#{request.protocol}#{host}#{port}"
  end

  private

  def exchange_code
    grant = OauthGrant.redeem(params[:code].to_s)
    return token_error("invalid_grant", "That code is wrong, used, or more than ten minutes old.") unless grant
    return token_error("invalid_grant", "That code was given to another tool.") unless grant.oauth_client.uid == params[:client_id].to_s
    return token_error("invalid_grant", "redirect_uri doesn't match the one the code was given for.") unless grant.redirect_uri == params[:redirect_uri].to_s
    return token_error("invalid_grant", "code_verifier doesn't match.") unless grant.verifier_matches?(params[:code_verifier].to_s)
    return token_error("invalid_grant", "#{grant.organization.name} isn't on Pro.") unless grant.organization.on_paid_plan?

    key = nil
    tokens = nil
    OauthGrant.transaction do
      grant.update!(used_at: Time.current)
      key, = ApiKey.issue!(organization: grant.organization, name: grant.oauth_client.name, access: grant.access, kind: "connection",
                           created_by: grant.user, oauth_client: grant.oauth_client)
      tokens = key.rotate_connection_tokens!
    end
    grant.oauth_client.update_column(:last_used_at, Time.current)
    render_tokens(key, *tokens)
  end

  def refresh
    key = ApiKey.active.connections.find_by(refresh_token_digest: ApiKey.digest(params[:refresh_token].to_s))
    return token_error("invalid_grant", "That refresh token is wrong, or the tool was disconnected.") unless key
    return token_error("invalid_grant", "That refresh token was given to another tool.") if params[:client_id].present? && key.oauth_client&.uid != params[:client_id].to_s

    render_tokens(key, *key.rotate_connection_tokens!)
  end

  def render_tokens(key, access_token, refresh_token)
    response.headers["Cache-Control"] = "no-store"
    render json: { access_token: access_token, token_type: "Bearer", expires_in: ApiKey::CONNECTION_TOKEN_LIFETIME.to_i,
                   refresh_token: refresh_token, scope: key.access }
  end

  def token_error(code, description)
    render json: { error: code, error_description: description }, status: :bad_request
  end

  # The request a tool sent the person here with, checked before anything
  # is shown: a known client, one of its redirect addresses, PKCE S256.
  def load_authorization_request
    @client = OauthClient.find_by(uid: params[:client_id].to_s)
    return render_bad_request("CocoScout doesn't know the tool that sent you here. Try connecting again from the tool.") unless @client
    return render_bad_request("That tool asked to come back to an address it didn't register.") unless @client.redirect_allowed?(params[:redirect_uri])
    unless params[:response_type] == "code" && params[:code_challenge].present? && params[:code_challenge_method] == "S256"
      redirect_to redirect_with(error: "invalid_request", error_description: "PKCE with S256 is required."), allow_other_host: true
    end
  end

  def render_bad_request(message)
    @message = message
    render :error, status: :bad_request
  end

  def redirect_with(**query)
    uri = URI.parse(params[:redirect_uri].to_s)
    pairs = URI.decode_www_form(uri.query.to_s) + query.compact.map { |k, v| [ k.to_s, v.to_s ] }
    pairs << [ "state", params[:state].to_s ] if params[:state].present?
    uri.query = URI.encode_www_form(pairs)
    uri.to_s
  end

  # Organizations the person manages that are on Pro.
  def organizations_for(user)
    user.accessible_organizations.order(:name).select { |o| o.manageable_by?(user) && o.on_paid_plan? }
  end
end
