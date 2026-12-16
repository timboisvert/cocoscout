# frozen_string_literal: true

module Authentication
  extend ActiveSupport::Concern

  included do
    before_action :require_authentication
    helper_method :authenticated?
  end

  class_methods do
    def allow_unauthenticated_access(**options)
      skip_before_action :require_authentication, **options
    end
  end

  private

  def authenticated?
    resume_session
  end

  def require_authentication
    resume_session || request_authentication
  end

  def resume_session
    Current.session ||= find_session_by_cookie
  end

  def find_session_by_cookie
    Session.find_by(id: cookies.signed[:session_id]) if cookies.signed[:session_id]
  end

  def request_authentication
    # A page's JSON fetch (a poll after the session ended) gets a 401, not a
    # redirect it would follow to the sign-in page as JSON, which has no
    # JSON to give (Sentry, AuthController#signin MissingTemplate; Tim,
    # 2026-11-27).
    return head(:unauthorized) if request.format.json?

    session[:return_to_after_authenticating] = return_to_after_authenticating_url
    # The app opens on its welcome screen, not straight onto the form.
    redirect_to request.user_agent.to_s.include?("Turbo Native") ? welcome_path : signin_path
  end

  # The session rides in a 4KB cookie, so a long address (a GET form's
  # worth of fields, say) comes back without its query rather than overflowing
  # the cookie into a 500 on the way to the sign-in page.
  RETURN_TO_URL_LIMIT = 2_000

  def return_to_after_authenticating_url
    url = request.url
    url.bytesize <= RETURN_TO_URL_LIMIT ? url : request.base_url + request.path
  end

  def after_authentication_url
    session.delete(:return_to_after_authenticating) || root_url
  end

  # Where to land someone who just authenticated (signup, signin, or a
  # password-reset that signs them in). Stashed return paths always win —
  # an invitation, tokened form, or interrupted deep link keeps its promise
  # regardless of how the user ended up authenticating. A brand-new signup
  # who clicked a producer CTA (see SignupTracking) lands on the producer
  # side; everyone else falls back to the dashboard they last used, which
  # for a new user defaults to the talent dashboard.
  def post_authentication_landing_path(user, new_signup: false)
    stashed = session.delete(:return_to) || session.delete(:return_to_after_authenticating)
    # Intent is single-use: consume it even when a stashed path outranks it,
    # so it can't misroute a later signin (e.g. on a shared browser).
    intent = session.delete(:signup_intent)
    plan = session.delete(:signup_plan)
    interval = session.delete(:signup_plan_interval)
    return stashed if stashed.present?

    if new_signup && intent == "producer"
      return producer_intent_landing_path(plan: plan, interval: interval)
    end
    # They pressed "Make yours" on a performer's page: their own page, ready
    # to fill in, and never the dashboard.
    return profile_path if new_signup && intent == "page"

    waiting = first_visit_path_for(user) || contract_to_place_path_for(user)
    return waiting if waiting
    return manage_producer_setup_path if new_signup && intent.nil? && asks_what_brings_them?(user)

    last_mode_path(user)
  end

  # A new person who said nothing about why they came is asked: "What brings
  # you to CocoScout?" (FirstSetup; Tim, 2026-12-16). Not in the app, which
  # never offers producing, not someone already on a team, and not someone an
  # organization had already added: we know why they're here.
  def asks_what_brings_them?(user)
    !turbo_native_app? && user.accessible_organizations.none? && !user.person&.organizations&.any?
  end

  # Someone who runs an organization has a live contract that lives nowhere
  # yet, and has never been asked where it should go: this sign-in opens
  # their own organization's Contracts page, in production mode, with every
  # such contract and one button at the top, once
  # (ContractLanding.unplaced_contract_for; My::ContractPlacementsController).
  # It was the four connect steps, once per contract, sign-in after sign-in.
  def contract_to_place_path_for(user)
    contract = ContractLanding.unplaced_contract_for(user)
    home = contract && ContractLanding.homes_for(user)[contract.id]
    return nil unless home

    asked = ContractLanding.unplaced_contracts_for(user).select { |unplaced| unplaced.connect_offered_at.nil? }
    Contract.where(id: asked.map(&:id)).update_all(connect_offered_at: Time.current)
    session[:current_organization_id] = {} unless session[:current_organization_id].is_a?(Hash)
    session[:current_organization_id][user.id.to_s] = home
    manage_contracts_with_you_path
  end

  # An organization was made for this person so their contract had one to
  # live in (ContractLanding), and they haven't opened it: this sign-in
  # opens its first-visit page, once (Tim, 2026-11-30: no notice is sent;
  # "they'll see it when they log in next"). nil otherwise, and on a V1
  # install, which has no production mode.
  def first_visit_path_for(user)
    organization = ContractLanding.unopened_organization_for(user)
    return nil unless organization && NativeAppVersion.production_mode?(request.user_agent)

    session[:current_organization_id] = {} unless session[:current_organization_id].is_a?(Hash)
    session[:current_organization_id][user.id.to_s] = organization.id
    manage_welcome_path
  end

  # The mode this person last used: production mode (/manage) or My. V1
  # installs have no /manage (it opens in Safari), so they always get My;
  # V1.1 builds and browsers get the last mode used. The app's /start.
  # This browser's cookie first; on a new phone, the mode remembered on the
  # account (users.last_mode).
  def last_mode_path(user)
    last_dashboard_prefs = cookies.encrypted[:last_dashboard]
    last_dashboard_prefs = {} unless last_dashboard_prefs.is_a?(Hash)
    case last_dashboard_prefs[user.id.to_s] || user.last_mode
    when "manage" then NativeAppVersion.production_mode?(request.user_agent) ? manage_path : my_dashboard_path
    else my_dashboard_path
    end
  end

  # Where a fresh producer-intent signup starts producing. The plan/interval
  # a "Go Pro" CTA carried ride along as query params and are re-allowlisted
  # by the setup flow.
  def producer_intent_landing_path(plan: nil, interval: nil)
    if plan == "pro"
      manage_producer_setup_path(from: "producer", plan: plan, interval: interval)
    else
      manage_producer_setup_path(from: "producer")
    end
  end

  # sign_in_method: how this device got in (password, code, reset_link, and
  # later apple, google, passkey), for the Account page's list of devices.
  def start_new_session_for(user, sign_in_method: nil)
    # They came through a sales lead's own link (SignupTracking).
    Sales::Linker.claim!(session.delete(:signup_lead), user) if session[:signup_lead]
    user.sessions.create!(user_agent: request.user_agent, ip_address: request.remote_ip,
                          sign_in_method: sign_in_method).tap do |session|
      Current.session = session
      cookies.signed.permanent[:session_id] = { value: session.id, httponly: true, same_site: :lax }
    end
  end

  def terminate_session
    Current.session.destroy
    cookies.delete(:session_id)
  end
end
