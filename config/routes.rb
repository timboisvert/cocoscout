# frozen_string_literal: true

Rails.application.routes.draw do
  # The sales domain (Sales::Settings.host), kept apart from ours: a lead's
  # own sign-up link, the unsubscribe page, and everything else on to
  # cocoscout.com.
  constraints(->(request) { Sales::Settings.host && request.host.delete_prefix("www.") == Sales::Settings.host }) do
    get  "/l/:token", to: "lead_links#show"
    get  "/u/:token", to: "sales_unsubscribes#show", constraints: { token: %r{[^/]+} }
    post "/u/:token", to: "sales_unsubscribes#create", constraints: { token: %r{[^/]+} }
    post "/u/:token/back", to: "sales_unsubscribes#undo", constraints: { token: %r{[^/]+} }
    # Every other address, the sign-in page too, opens on cocoscout.com
    # (Tim, 2026-12-16): no part of the app answers on the sales domain.
    on_ours = redirect(status: 302) { |_params, request| "https://cocoscout.com#{request.fullpath}" }
    root to: on_ours, as: :sales_domain_root
    match "*path", to: on_ours, via: :all, format: false, as: :sales_domain_rest
  end
  get  "/l/:token",      to: "lead_links#show",            as: "lead_link"
  get  "/u/:token",      to: "sales_unsubscribes#show",    as: "sales_unsubscribe",  constraints: { token: %r{[^/]+} }
  post "/u/:token",      to: "sales_unsubscribes#create",  constraints: { token: %r{[^/]+} }
  post "/u/:token/back", to: "sales_unsubscribes#undo",    as: "sales_resubscribe", constraints: { token: %r{[^/]+} }

  root "home#new_landing"

  # Utility
  get "/up", to: proc { [ 200, {}, [ "OK" ] ] }

  # Error pages
  match "/404", to: "errors#not_found", via: :all
  match "/422", to: "errors#unprocessable", via: :all
  match "/500", to: "errors#internal_error", via: :all

  # Webhooks (external services)
  post "/webhooks/stripe", to: "stripe_webhooks#create", as: "stripe_webhook"
  # Emails to followers: what Mailgun saw happen to them (Mailing lists, V1.1).
  post "/webhooks/mailgun", to: "mailgun_webhooks#create", as: "mailgun_webhook"
  post "/webhooks/square", to: "square_webhooks#create", as: "square_webhook"

  # Where a form on an organization's own website posts (WebsiteForm): its
  # short key from ShortKeyService.
  post    "/f/:code", to: "website_form_posts#create", as: "website_form_post"
  match   "/f/:code", to: "website_form_posts#preflight", via: :options

  # A newsletter's own counters (FollowerEmailTracking): its one-pixel
  # picture, and each of its links on the way to where it goes.
  get  "/e/o/:token",       to: "email_tracking#open",  as: "email_open"
  get  "/e/c/:token/:link", to: "email_tracking#click", as: "email_click"

  # The unsubscribe link on every email to followers.
  get  "/followers/unsubscribe/:token",             to: "follower_unsubscribes#show",        as: "follower_unsubscribe"
  post "/followers/unsubscribe/:token",             to: "follower_unsubscribes#create"
  post "/followers/unsubscribe/:token/resubscribe", to: "follower_unsubscribes#resubscribe", as: "follower_resubscribe"
  # Following from an organization's ticket page: the link in the one email
  # that confirms the address (TicketPageFollow).
  get  "/followers/confirm/:token",                 to: "ticket_page_follows#show",          as: "follow_confirm"
  # A list's own sign-up page (FollowerSignup): the address behind an
  # organization's QR code, the link for its profile, and the form on its
  # own website. An address goes in, and the link in one email confirms it.
  # Its key is the list's short code from ShortKeyService.
  # A donation campaign's own page (1.6): its key is the campaign's short
  # code from ShortKeyService.
  get  "/d/:code",                                  to: "donation_campaign_pages#show",      as: "donation_campaign_page", constraints: { code: /[A-Za-z0-9]{4,12}/ }
  post "/d/:code",                                  to: "donation_campaign_pages#create",    constraints: { code: /[A-Za-z0-9]{4,12}/ }
  get  "/m/:code",                                  to: "follower_signups#show",             as: "mailing_list_signup"
  post "/m/:code",                                  to: "follower_signups#create"
  get  "/follow/confirm/:token",                    to: "follower_signups#confirm",          as: "follow_signup_confirm"
  # The page's address before the short codes (until 2026-12-07), which is
  # still on profiles, printed QR codes, and forms on organizations' own
  # websites: it goes on to /m/, and a form's post is still taken.
  get  "/follow/:key",                              to: "follower_signups#moved",            as: "old_follow_signup"
  post "/follow/:key",                              to: "follower_signups#create"

  # The Scouting Report, CocoScout's own newsletter (newsletters plan, step
  # 5), on the website: every sent issue, the link at an issue's foot that
  # stops it (mail apps' one-click unsubscribe posts there), and the link
  # that opens a feature inside the reader's own organization.
  get  "/scouting-report",                     to: "scouting_reports#index",   as: "scouting_report"
  get  "/scouting-report/stop/:token",         to: "scouting_reports#stop",    as: "scouting_report_stop", constraints: { token: %r{[^/]+} }
  post "/scouting-report/stop/:token",         to: "scouting_reports#stopped", constraints: { token: %r{[^/]+} }
  post "/scouting-report/stop/:token/back-on", to: "scouting_reports#back_on", as: "scouting_report_back_on", constraints: { token: %r{[^/]+} }
  get  "/scouting-report/open/:feature",       to: "scouting_reports#open",    as: "scouting_report_open"
  get  "/scouting-report/:issue",              to: "scouting_reports#show",    as: "scouting_report_issue"

  # The MCP server at mcp.cocoscout.com: Claude, ChatGPT, and other tools
  # use CocoScout through the API's own endpoints (Mcp::ServerController).
  constraints(SubdomainConstraint.new("mcp")) do
    get  "/.well-known/oauth-protected-resource(/*rest)", to: "mcp/server#resource_metadata", format: false
    get  "/.well-known/oauth-authorization-server", to: "oauth#metadata", format: false
    post "/", to: "mcp/server#handle", as: "mcp_server"
    post "/mcp", to: "mcp/server#handle"
    match "/", to: "mcp/server#not_allowed", via: %i[get delete]
    match "/mcp", to: "mcp/server#not_allowed", via: %i[get delete]
    match "*path", to: "mcp/server#not_found", via: :all
  end

  # The CocoScout API at api.cocoscout.com/v1 (plan: ~/.claude/plans/cocoscout-api.md).
  # Reads for any key; writes for read-and-write keys. Everything is scoped to
  # the key's organization (PublicApi::V1::BaseController).
  constraints(SubdomainConstraint.new("api")) do
    scope "v1", module: "public_api/v1", as: "public_api_v1", defaults: { format: :json } do
      get "organization", to: "organization#show", as: :organization
      # The box office itself: open or not, its address, who pays the fees.
      get "box_office", to: "box_office#show", as: :box_office
      put "box_office", to: "box_office#update"
      resources :locations, only: %i[index show create update]
      resources :productions, only: %i[index show create update] do
        member do
          get :ticketing
          put :ticketing, action: :update_ticketing
        end
      end
      # A date with no cast, staff, contract, sign-ups, or students can be
      # moved or canceled here, through the app's own cancel-or-move
      # (Api::DateChanges; Tim, 2026-12-09). Any other date is changed in
      # CocoScout, where each of them is notified (Tim, 2026-11-26).
      resources :shows, only: %i[index show create] do
        member do
          get :sales
          put :sold_elsewhere
          put :ticketing
          post :move
          post :cancel
        end
      end
      get "reports/ticket_sales", to: "reports#ticket_sales", as: :ticket_sales_report
      resources :ticket_types, only: %i[create update destroy]
      resources :orders, only: %i[index show create] do
        member do
          get :refund_quote
          post :refunds
          post :move
        end
      end
      resources :tickets, only: %i[index show], param: :code do
        member do
          post :check_in
          delete "check_in", action: :uncheck, as: :uncheck
        end
      end
      resources :checkouts, only: %i[create show]
      resources :comps, only: %i[create]
      resources :passes, only: %i[index show]
      resources :products, only: %i[index]
      resources :discount_codes, only: %i[index show create update destroy]
      resources :courses, only: %i[index show] do
        member do
          get :registrations
          post :checkouts, action: :checkout
        end
      end
      resources :mailing_lists, only: %i[index show]
      resources :patrons, only: %i[index show]
      resources :followers, only: %i[index show create] do
        member { post :unsubscribe }
      end
      resources :webhook_endpoints, only: %i[index create destroy] do
        member { post :test }
      end
    end
    get "/", to: "public_api/v1/organization#home", defaults: { format: :json }
    get "/v1", to: "public_api/v1/organization#home", defaults: { format: :json }
    match "*path", to: "public_api/v1/organization#not_found", via: :all, defaults: { format: :json }
  end

  # API (Hotwire Native mobile apps)
  namespace :api do
    namespace :v1 do
      post "sessions", to: "sessions#create"
      delete "sessions", to: "sessions#destroy"
      resources :push_tokens, only: [ :create, :destroy ], param: :id
    end
  end

  # Landing pages
  get "/for-performers", to: "home#new_performers", as: "performers"
  get "/for-producers", to: "home#new_producers", as: "producers"
  get "/pricing", to: "home#pricing", as: "pricing"
  # The page that sells ticketing (Tim, 2026-12-11). The home page and every
  # audience page link to it from home/_ticketing_section.
  get "/ticketing", to: "home#ticketing", as: "ticketing"
  # Every audience on one page, and a page written for each of them
  # (MarketingAudiences::PAGES). Two of them keep the older addresses above.
  get "/for", to: "home#who_its_for", as: "who_its_for"
  get "/who-its-for", to: redirect("/for")
  get "/for/:audience", to: "home#audience", as: "audience"

  # Signing Claude, ChatGPT, and other MCP tools in (OauthController).
  get  "/.well-known/oauth-authorization-server", to: "oauth#metadata", as: "oauth_metadata", format: false
  post "/oauth/register",  to: "oauth#register",  as: "oauth_register"
  get  "/oauth/authorize", to: "oauth#authorize", as: "oauth_authorize"
  post "/oauth/authorize", to: "oauth#approve"
  post "/oauth/token",     to: "oauth#token",     as: "oauth_token"

  # CocoScout for Developers (plan: ~/.claude/plans/cocoscout-api.md): the
  # overview, Claude and ChatGPT over MCP, the API reference (open to
  # everyone), guides, and the files tools read.
  get "/developers",                     to: "developers#index",     as: "developers"
  get "/developers/mcp",                 to: "developers#mcp",       as: "developers_mcp"
  get "/developers/reference(/:topic)",  to: "developers#reference", as: "developers_reference"
  get "/developers/guides",              to: "developers#guides",    as: "developers_guides"
  get "/developers/guides/:slug",        to: "developers#guide",     as: "developers_guide"
  get "/developers/changelog",           to: "developers#changelog", as: "developers_changelog"
  get "/developers/openapi.json",        to: "developers#openapi",   as: "developers_openapi", format: false
  get "/developers/llms.txt",            to: "developers#llms",      as: "developers_llms", format: false

  # The marketing site was reviewed under /new before it launched (Tim,
  # 2026-12-05). Those addresses land on the real ones.
  get "/new", to: redirect("/")
  get "/new/who-its-for", to: redirect("/for")
  get "/new/*rest", to: redirect("/%{rest}")

  # SketchFest is over (taken down 2026-11-22); its flyers' QR codes still
  # point at /sketchfest, so they land on the home page.
  get "/sketchfest(/*rest)", to: redirect("/")

  # Legacy route (can be removed later)
  get "home/index", to: redirect("/")

  # Legal pages
  get "/terms", to: "legal#terms", as: "terms"
  get "/privacy", to: "legal#privacy", as: "privacy"
  get "/support", to: "legal#support", as: "support"

  # cocoscout.com/app: the one address for the app. A phone goes straight to
  # its own store; a desktop sees both badges and a QR code.
  get "/app", to: "home#app", as: "get_the_app"

  # Back into the iOS app from its secure sheet (Stripe bank setup).
  get "/app/return", to: "app_returns#show", as: "app_return"

  # The apps' own sign-in screens (sign-in plan phase 3): JSON steps that
  # start the web view's session (App::SignInController).
  scope "/app/sign_in", controller: "app/sign_in", as: "app_sign_in" do
    get  "nonce",      action: :nonce,      as: "nonce"
    post "start_over", action: :start_over, as: "start_over"
    post "identify",   action: :identify,   as: "identify"
    post "password",   action: :password,   as: "password"
    post "send_code",  action: :send_code,  as: "send_code"
    post "code",       action: :code,       as: "code"
    post "create",     action: :create,     as: "create"
    post "provider",   action: :provider,   as: "provider"
    post "exchange",   action: :exchange,   as: "exchange"
    post "connect",    action: :connect,    as: "connect"
    post "add_email",  action: :add_email,  as: "add_email"
    get  "passkey_options", action: :passkey_options, as: "passkey_options"
    post "passkey",    action: :passkey,    as: "passkey"
  end

  # The apps make a passkey for the account they're signed in to
  # (App::PasskeysController).
  get  "/app/passkeys/options", to: "app/passkeys#options", as: "app_passkey_options"
  post "/app/passkeys",         to: "app/passkeys#create",  as: "app_passkeys"

  # The app's first screen when signed out (WelcomeController).
  get   "/welcome",       to: "welcome#show",         as: "welcome"

  # Authentication
  # The no-login page where someone outside adds a production's images and
  # words (AssetRequest; Tim, 2026-11-19).
  get   "/upload/:token",                   to: "asset_requests#show",      as: "asset_request"
  post  "/upload/:token/files",             to: "asset_requests#upload",    as: "asset_request_upload"
  patch "/upload/:token/text/:spec_id",     to: "asset_requests#save_text", as: "asset_request_text"
  get   "/signup",        to: "auth#signup",          as: "signup"
  post  "/signup",        to: "auth#handle_signup",   as: "handle_signup"
  get   "/signin",        to: "auth#signin",          as: "signin"
  # Notifications (V1.1 plan §9): universal, in neither mode; the bell opens them.
  # The one Messages page, in either mode's frame (MessagesController); the
  # old My and production inboxes redirect here.
  get   "/messages",               to: "messages#index",            as: "messages"
  post  "/messages/read",          to: "messages#mark_all_read",    as: "read_messages"
  get   "/notifications",          to: "notifications#index",       as: "notifications"
  get   "/notifications/:id/open", to: "notifications#open",        as: "open_notification"
  get   "/notifications/:id",      to: "notifications#show",        as: "notification", constraints: { id: /\d+/ }
  post  "/notifications/read",     to: "notifications#mark_all_read", as: "read_notifications"
  post  "/notifications/switch-without-asking", to: "notifications#switch_without_asking", as: "notifications_switch_without_asking"
  # Where the V1.1 app opens: the mode last used (StartController).
  get   "/start",         to: "start#show",           as: "start"
  post  "/signin",        to: "auth#handle_signin",   as: "handle_signin"
  get   "/signout",       to: "auth#signout",         as: "signout"

  # Continue with Apple and Continue with Google (sign-in plan phase 2;
  # SignIn::ProvidersController). The fixed paths come before /auth/:provider.
  get    "/auth/google/callback",     to: "sign_in/providers#google_callback",     as: "google_sign_in_callback"
  post   "/auth/apple/callback",      to: "sign_in/providers#apple_callback",      as: "apple_sign_in_callback"
  get    "/auth/apple/return",        to: "sign_in/providers#apple_return",        as: "apple_sign_in_return"
  post   "/auth/apple/notifications", to: "sign_in/providers#apple_notifications", as: "apple_sign_in_notifications"
  get    "/auth/app/:provider",       to: "sign_in/providers#app_start",           as: "app_sign_in_provider_start", constraints: { provider: /apple|google/ }
  get    "/auth/continue",            to: "sign_in/providers#continue",            as: "sign_in_provider_continue"
  post   "/auth/continue",            to: "sign_in/providers#handle_continue"
  # Passkeys on /signin's email field (SignIn::PasskeysController).
  get    "/auth/passkey/options",     to: "sign_in/passkeys#options",              as: "sign_in_passkey_options"
  post   "/auth/passkey",             to: "sign_in/passkeys#create",               as: "sign_in_passkey"
  post   "/auth/:provider",           to: "sign_in/providers#start",               as: "sign_in_provider", constraints: { provider: /apple|google/ }
  delete "/auth/:provider",           to: "sign_in/providers#disconnect",          as: "disconnect_sign_in_provider", constraints: { provider: /apple|google/ }
  get   "/password",      to: "auth#password",        as: "password"
  post  "/password",      to: "auth#handle_password", as: "handle_password"
  get   "/reset/:token",  to: "auth#reset",           as: "reset"
  post  "/reset/:token",  to: "auth#handle_reset",    as: "handle_reset"

  # Public organization invite link - anyone can join via this link
  get  "/join/:token", to: "organization_join#show", as: "join_organization"
  post "/join/:token", to: "organization_join#join", as: "do_join_organization"

  # Public, no-login Stripe bank onboarding for payees without an account
  # (guests, one-timers, contractors). Signed token resolves to the payee.
  get  "/pay/setup/:token",        to: "payee_onboarding#show",            as: "payee_onboarding"
  post "/pay/setup/:token/connect", to: "payee_onboarding#connect",         as: "payee_onboarding_connect"
  get  "/pay/setup/:token/return", to: "payee_onboarding#return_from_stripe", as: "payee_onboarding_return"

  # Public, no-login contract payment link. The token names one payment.
  get  "/pay/contract/:token",          to: "contract_payment_checkout#show",     as: "pay_contract"
  post "/pay/contract/:token/checkout", to: "contract_payment_checkout#checkout", as: "pay_contract_checkout"
  get  "/pay/contract/:token/success",  to: "contract_payment_checkout#success",  as: "pay_contract_success"
  get  "/pay/contract/:token/invoice",  to: "contract_payment_checkout#invoice",  as: "pay_contract_invoice", defaults: { format: "pdf" }

  # Public, no-login invoice link (an invoice to anyone, plan D2). The token names one invoice.
  get  "/pay/invoice/:token",          to: "invoice_checkout#show",     as: "pay_invoice"
  post "/pay/invoice/:token/checkout", to: "invoice_checkout#checkout", as: "pay_invoice_checkout"
  get  "/pay/invoice/:token/success",  to: "invoice_checkout#success",  as: "pay_invoice_success"
  get  "/pay/invoice/:token/invoice",  to: "invoice_checkout#pdf",      as: "pay_invoice_pdf", defaults: { format: "pdf" }

  # Public, no-login contract signing link. The token names one contract.
  get  "/sign/contract/:token",      to: "contract_signing#show",    as: "sign_contract"
  post "/sign/contract/:token",      to: "contract_signing#sign"
  get  "/sign/contract/:token/done", to: "contract_signing#success", as: "sign_contract_success"

  # ------------------------------------------------------------------
  # Open Mic Finder — public surface
  # ------------------------------------------------------------------
  namespace :mics, path: "mics" do
    # Sitemaps (kept tight near the namespace start so they're easy to spot).
    get "sitemap.xml",            to: "sitemaps#index",  as: :sitemap, defaults: { format: :xml }
    get "sitemap-:city_slug.xml", to: "sitemaps#city",   as: :sitemap_city,
        defaults: { format: :xml }, constraints: { city_slug: /[a-z0-9-]+/ }

    # JSON API for a single mic — defined BEFORE the HTML detail route so
    # `.json` requests don't get caught by the slug-greedy detail action.
    get "m/:slug.json", to: "api#show_mic",  as: :api_mic,  defaults: { format: :json }, constraints: { format: :json }

    # Mic detail (slug-routed).
    get "m/:slug",              to: "detail#show",       as: :detail

    # Search.
    get "search", to: "public#search", as: :search

    # Submission flow (sign-in required).
    get  "submit", to: "submissions#new",    as: :submit
    post "submit", to: "submissions#create", as: :create_submission
    get  "venues/lookup", to: "venues#lookup", as: :venues_lookup
    post "venues", to: "venues#create", as: :venues_create

    # Distance-origin: stores the user's chosen "search from here" point
    # in the session so the city-page distance slider can anchor to it.
    post "origin",       to: "origins#create",  as: :set_origin
    post "origin/clear", to: "origins#destroy", as: :clear_origin

    # Claim a mic.
    get  "m/:slug/claim",        to: "claims#new",     as: :claim
    post "m/:slug/claim",        to: "claims#create",  as: :create_claim
    get  "m/:slug/claim/thanks", to: "claims#thanks",  as: :claim_thanks

    # Challenge a producer claim on a mic.
    get  "m/:slug/challenge", to: "challenges#new",    as: :challenge
    post "m/:slug/challenge", to: "challenges#create", as: :create_challenge

    # Suggest edits on a mic.
    get  "m/:slug/suggest",         to: "suggestions#new",    as: :suggest
    post "m/:slug/suggest",         to: "suggestions#create", as: :create_suggestion
    get  "m/:slug/suggest/thanks",  to: "suggestions#thanks", as: :suggest_thanks

    # Owner dashboard.
    get "owner",                 to: "owner#index",          as: :owner
    get "owner/:slug",           to: "owner#show",           as: :owner_mic
    patch "owner/:slug",         to: "owner#update"
    delete "owner/:slug",        to: "owner#destroy",        as: :owner_destroy_mic
    post  "owner/:slug/verify",    to: "owner#verify",         as: :owner_verify
    post  "owner/:slug/status",    to: "owner#post_status",    as: :owner_post_status
    post  "owner/:slug/invite",    to: "owner#invite",         as: :owner_invite
    post  "owner/:slug/cancel_date", to: "owner#cancel_date",  as: :owner_cancel_date
    patch "owner/:slug/venue",       to: "owner#update_venue", as: :owner_update_venue
    post  "owner/:slug/move_venue",  to: "owner#move_venue",   as: :owner_move_venue
    get    "owner/:slug/owner_lookup", to: "owner#owner_lookup", as: :owner_lookup
    post   "owner/:slug/owners", to: "owner#add_owner", as: :owner_add_owner
    delete "owner/:slug/owners/:owner_id", to: "owner#remove_owner", as: :owner_remove_owner
    post   "owner/:slug/owners/:owner_id/set_lead", to: "owner#set_lead_owner", as: :owner_set_lead_owner
    post  "owner/:slug/suggestions/:suggestion_id/approve", to: "owner#approve_suggestion", as: :owner_approve_suggestion
    post  "owner/:slug/suggestions/:suggestion_id/reject",  to: "owner#reject_suggestion",  as: :owner_reject_suggestion
    post  "owner/:slug/links",     to: "owner#add_link",       as: :owner_add_link
    delete "owner/:slug/links/:link_id", to: "owner#remove_link", as: :owner_remove_link

    # Hub editor queues + admin queue.
    get "hubs/:slug",       to: "hubs#show",  as: :captain_hub, constraints: { slug: /[a-z0-9-]+/ }
    get "hubs/:slug/queue", to: "hubs#queue", as: :hub_queue,   constraints: { slug: /[a-z0-9-]+/ }
    post "hubs/:slug/submissions/:id/approve", to: "hubs#approve_submission", as: :hub_approve_submission, constraints: { slug: /[a-z0-9-]+/ }
    post "hubs/:slug/submissions/:id/reject",  to: "hubs#reject_submission",  as: :hub_reject_submission,  constraints: { slug: /[a-z0-9-]+/ }
    post "hubs/:slug/claims/:id/approve",      to: "hubs#approve_claim",      as: :hub_approve_claim,      constraints: { slug: /[a-z0-9-]+/ }
    post "hubs/:slug/claims/:id/reject",       to: "hubs#reject_claim",       as: :hub_reject_claim,       constraints: { slug: /[a-z0-9-]+/ }
    post "hubs/:slug/challenges/:id/resolve",  to: "hubs#resolve_challenge",  as: :hub_resolve_challenge,  constraints: { slug: /[a-z0-9-]+/ }
    post "hubs/:slug/suggestions/:id/approve", to: "hubs#approve_suggestion", as: :hub_approve_suggestion, constraints: { slug: /[a-z0-9-]+/ }
    post "hubs/:slug/suggestions/:id/reject",  to: "hubs#reject_suggestion",  as: :hub_reject_suggestion,  constraints: { slug: /[a-z0-9-]+/ }

    # My Mics — the single signed-in landing page (managed + favorited).
    get "my", to: "my#index", as: :my

    # City votes (public, no auth required).
    post "city_votes", to: "city_votes#create", as: :city_votes

    # Mic announcements (owner posts news to mic page + subscribers).
    post "m/:slug/announcements", to: "announcements#create",
         as: :create_announcement

    # Favorites + alerts (signed-in users).
    get   "favorites",                          to: "favorites#index",    as: :favorites
    post  "m/:slug/favorite",                   to: "favorites#toggle",   as: :favorite
    get   "alerts",                             to: "alerts#index",       as: :alerts
    post  "m/:slug/alert",                      to: "alerts#toggle",      as: :alert
    delete "alerts/:id",                        to: "alerts#destroy",     as: :alert_remove

    # Producer migration wizard.
    get  "owner/:slug/migrate", to: "migrate#show",   as: :owner_migrate
    post "owner/:slug/migrate", to: "migrate#create", as: :owner_perform_migrate

    # JSON API (read-only). `m/:slug.json` is defined earlier so it wins
    # over the HTML detail route.
    get ":city_slug.json", to: "api#by_city", as: :api_city, defaults: { format: :json }, constraints: { format: :json, city_slug: /[a-z0-9-]+/ }
    get ".json",           to: "api#index",   as: :api_index, defaults: { format: :json }, constraints: { format: :json }

    # City listing pages (hub-enriched when a CityHub exists for the slug).
    # Filter pivots live as URL segments where they buy SEO; everything else
    # rides as query params.
    get ":city_slug/tonight",                  to: "cities#tonight",   as: :city_tonight,
        constraints: { city_slug: /[a-z0-9-]+/ }
    get ":city_slug/tomorrow",                 to: "cities#tomorrow",  as: :city_tomorrow,
        constraints: { city_slug: /[a-z0-9-]+/ }
    get ":city_slug/this-week",                to: "cities#this_week", as: :city_this_week,
        constraints: { city_slug: /[a-z0-9-]+/ }
    get ":city_slug/map",                      to: "cities#map",       as: :city_map,
        constraints: { city_slug: /[a-z0-9-]+/ }
    get ":city_slug/:format_segment",          to: "cities#by_format", as: :city_by_format,
        constraints: { city_slug: /[a-z0-9-]+/,
                       format_segment: /standup|music|poetry|open-stage/ }
    get ":city_slug",                          to: "cities#show",      as: :city,
        constraints: { city_slug: /[a-z0-9-]+/ }
  end

  # Public homepage — must be outside the slug-greedy `:city_slug` route above.
  get "/mics", to: "mics/public#index", as: :mics_home

  # Account
  get   "/account",                       to: "account#show",                as: "account"
  patch "/account",                       to: "account#update"
  patch "/account/email",                 to: "account#update_email",        as: "update_email_account"
  # Choosing or changing the password, from the Account page's Sign-in
  # methods. Not ".../password": the app's page rules treat a path ending in
  # /password as the old forgot-password screen.
  get   "/account/choose-password",       to: "account#choose_password",     as: "choose_password_account"
  patch "/account/choose-password",       to: "account#update_password"
  post  "/account/choose-password/code",  to: "account#send_password_code",  as: "password_code_account"
  get   "/account/profiles",              to: "account#profiles",            as: "account_profiles"
  post  "/account/profiles",              to: "account#create_profile",      as: "create_profile_account"
  post  "/account/profiles/:id/set_default", to: "account#set_default_profile", as: "set_default_profile_account"
  post  "/account/profiles/:id/archive",  to: "account#archive_profile",     as: "archive_profile_account"
  get   "/account/notifications",         to: "account#notifications",       as: "account_notifications"
  patch "/account/notifications",         to: "account#update_notifications"
  get   "/account/organizations",         to: "account#organizations",       as: "account_organizations"
  delete "/account/organizations/:id/leave", to: "account#leave_organization", as: "leave_organization_account"
  delete "/account/app-sessions/:id",     to: "account#sign_out_app",        as: "sign_out_app_account"
  delete "/account/sessions/:id",         to: "account#sign_out_session",    as: "sign_out_session_account"
  delete "/account/sessions",             to: "account#sign_out_elsewhere",  as: "sign_out_elsewhere_account"
  post   "/account/deletion",             to: "account#request_deletion",    as: "request_deletion_account"
  delete "/account/deletion",             to: "account#cancel_deletion",     as: "cancel_deletion_account"
  post   "/account/passkeys/options",     to: "account_passkeys#options",    as: "passkey_options_account"
  post   "/account/passkeys",             to: "account_passkeys#create",     as: "passkeys_account"
  delete "/account/passkeys/:id",         to: "account_passkeys#destroy",    as: "passkey_account"

  # Superadmin
  scope "/superadmin" do
    # Sales (Superadmin::Sales*Controller): leads, their emails, the offer,
    # and commission. Superadmins only; never shown to an organization.
    get   "/sales",                           to: "superadmin/sales#index",                    as: "superadmin_sales"
    get   "/sales/settings",                  to: "superadmin/sales_settings#show",            as: "superadmin_sales_settings"
    patch "/sales/settings",                  to: "superadmin/sales_settings#update"
    post  "/sales/pause",                     to: "superadmin/sales_settings#pause",           as: "superadmin_sales_pause"
    delete "/sales/pause",                    to: "superadmin/sales_settings#resume"
    post  "/sales/reps",                      to: "superadmin/sales_settings#create_rep",      as: "superadmin_sales_reps"
    patch "/sales/reps/:id",                  to: "superadmin/sales_settings#update_rep",      as: "superadmin_sales_rep"
    get   "/sales/reps/:id/inbox",            to: "superadmin/sales_settings#connect",         as: "superadmin_sales_inbox"
    delete "/sales/reps/:id/inbox",           to: "superadmin/sales_settings#disconnect"
    get   "/sales/inbox/callback",            to: "superadmin/sales_settings#callback",        as: "superadmin_sales_inbox_callback"
    post  "/sales/stops",                     to: "superadmin/sales_settings#stop",            as: "superadmin_sales_stops"
    get   "/sales/offer",                     to: "superadmin/sales_offer#show",               as: "superadmin_sales_offer"
    patch "/sales/offer",                     to: "superadmin/sales_offer#update"
    get   "/sales/commission",                to: "superadmin/sales_commission#show",          as: "superadmin_sales_commission"
    post  "/sales/commission/:id/paid",       to: "superadmin/sales_commission#paid",          as: "superadmin_sales_commission_paid"
    get   "/sales/emails",                    to: "superadmin/sales_emails#index",             as: "superadmin_sales_emails"
    get   "/sales/emails/today",              to: "superadmin/sales_emails#today",             as: "superadmin_sales_today"
    post  "/sales/emails/today/:lead_id/approve", to: "superadmin/sales_emails#approve",       as: "superadmin_sales_approve"
    post  "/sales/emails/today/:lead_id/skip", to: "superadmin/sales_emails#skip",             as: "superadmin_sales_skip"
    get   "/sales/emails/follow_ups",         to: "superadmin/sales_emails#follow_ups",        as: "superadmin_sales_follow_ups"
    patch "/sales/emails/follow_ups/:id",     to: "superadmin/sales_emails#hold",              as: "superadmin_sales_follow_up"
    get   "/sales/emails/programs/:id",       to: "superadmin/sales_emails#program",           as: "superadmin_sales_program"
    patch "/sales/emails/programs/:id",       to: "superadmin/sales_emails#update_program"
    post  "/sales/emails/programs/:id/test",  to: "superadmin/sales_emails#test_program",      as: "superadmin_sales_program_test"
    get   "/sales/emails/texts",              to: "superadmin/sales_texts#index",              as: "superadmin_sales_texts"
    post  "/sales/emails/texts",              to: "superadmin/sales_texts#create"
    get   "/sales/emails/texts/:id/edit",     to: "superadmin/sales_texts#edit",               as: "edit_superadmin_sales_text"
    patch "/sales/emails/texts/:id",          to: "superadmin/sales_texts#update",             as: "superadmin_sales_text"
    delete "/sales/emails/texts/:id",         to: "superadmin/sales_texts#destroy"
    post  "/sales/emails/texts/:id/preview",  to: "superadmin/sales_texts#preview",            as: "superadmin_sales_text_preview"
    post  "/sales/emails/texts/:id/test",     to: "superadmin/sales_texts#test",               as: "superadmin_sales_text_test"
    get   "/sales/emails/texts/:id/versions", to: "superadmin/sales_texts#versions",           as: "superadmin_sales_text_versions"
    post  "/sales/emails/texts/:id/versions/:version_id", to: "superadmin/sales_texts#bring_back", as: "superadmin_sales_text_version"
    get   "/sales/leads",                     to: "superadmin/sales_leads#index",              as: "superadmin_sales_leads"
    post  "/sales/leads",                     to: "superadmin/sales_leads#create"
    get   "/sales/leads/new",                 to: "superadmin/sales_leads#new",                as: "new_superadmin_sales_lead"
    post  "/sales/leads/bulk",                to: "superadmin/sales_leads#bulk",               as: "bulk_superadmin_sales_leads"
    get   "/sales/leads/sheets/new",          to: "superadmin/sales_sheets#new",               as: "new_superadmin_sales_sheet"
    post  "/sales/leads/sheets",              to: "superadmin/sales_sheets#create",            as: "superadmin_sales_sheets"
    get   "/sales/leads/sheets/:id",          to: "superadmin/sales_sheets#show",              as: "superadmin_sales_sheet"
    patch "/sales/leads/sheets/:id",          to: "superadmin/sales_sheets#update"
    delete "/sales/leads/sheets/:id",         to: "superadmin/sales_sheets#destroy"
    post  "/sales/leads/sheets/:id/answer",   to: "superadmin/sales_sheets#answer",            as: "superadmin_sales_sheet_answer"
    post  "/sales/leads/sheets/:id/add",      to: "superadmin/sales_sheets#add",               as: "superadmin_sales_sheet_add"
    get   "/sales/leads/:id",                 to: "superadmin/sales_leads#show",               as: "superadmin_sales_lead"
    get   "/sales/leads/:id/edit",            to: "superadmin/sales_leads#edit",               as: "edit_superadmin_sales_lead"
    patch "/sales/leads/:id",                 to: "superadmin/sales_leads#update"
    delete "/sales/leads/:id",                to: "superadmin/sales_leads#destroy"
    patch "/sales/leads/:id/stage",           to: "superadmin/sales_leads#stage",              as: "stage_superadmin_sales_lead"
    patch "/sales/leads/:id/next_step",       to: "superadmin/sales_leads#next_step",          as: "next_step_superadmin_sales_lead"
    post  "/sales/leads/:id/note",            to: "superadmin/sales_leads#note",               as: "note_superadmin_sales_lead"
    post  "/sales/leads/:id/contacts",        to: "superadmin/sales_leads#save_contact",       as: "contacts_superadmin_sales_lead"
    delete "/sales/leads/:id/contacts/:contact_id", to: "superadmin/sales_leads#remove_contact", as: "contact_superadmin_sales_lead"
    get   "/sales/leads/:id/reply",           to: "superadmin/sales_replies#new",              as: "reply_superadmin_sales_lead"
    post  "/sales/leads/:id/reply",           to: "superadmin/sales_replies#create"
    post  "/sales/leads/:id/answered",        to: "superadmin/sales_replies#answered",         as: "answered_superadmin_sales_lead"
    post  "/sales/leads/:id/link",            to: "superadmin/sales_links#create",             as: "link_superadmin_sales_lead"
    post  "/sales/matches/:id",               to: "superadmin/sales_links#answer",             as: "superadmin_sales_match"
    post  "/organizations/:id/sales_rep",     to: "superadmin/sales_links#give_rep",           as: "organization_sales_rep"
    delete "/organizations/:id/sales_rep",    to: "superadmin/sales_links#end_commission"
    get  "/",                   to: "superadmin#index",               as: "superadmin"
    post "/impersonate",        to: "superadmin#impersonate",         as: "impersonate_user"
    get  "/search_users",       to: "superadmin#search_users",        as: "search_users"
    post "/stop_impersonating", to: "superadmin#stop_impersonating",  as: "stop_impersonating_user"
    post "/change_email",       to: "superadmin#change_email",        as: "change_email_user"
    get  "/email_logs",         to: "superadmin#email_logs",          as: "email_logs"
    get  "/email_logs/:id",     to: "superadmin#email_log",           as: "email_log"
    # The addresses nothing ordinary is sent to, and taking one off the list.
    get    "/do-not-email",     to: "superadmin/email_suppressions#index",   as: "superadmin_do_not_email"
    delete "/do-not-email/:id", to: "superadmin/email_suppressions#destroy", as: "superadmin_do_not_email_address", constraints: { id: /\d+/ }
    get  "/queue",              to: "superadmin#queue",               as: "queue_monitor"
    get  "/queue/failed",       to: "superadmin#queue_failed",        as: "queue_failed"
    post "/queue/retry/:id",    to: "superadmin#queue_retry",         as: "queue_retry"
    post "/queue/retry_all_failed", to: "superadmin#queue_retry_all_failed", as: "queue_retry_all_failed"
    delete "/queue/job/:id",    to: "superadmin#queue_delete_job",    as: "queue_delete_job"
    delete "/queue/clear_failed", to: "superadmin#queue_clear_failed", as: "queue_clear_failed"
    delete "/queue/clear_pending", to: "superadmin#queue_clear_pending", as: "queue_clear_pending"
    post "/queue/run_recurring/:job_key", to: "superadmin#queue_run_recurring_job", as: "queue_run_recurring_job"
    get "/people", to: "superadmin#people_list", as: "people_list"
    delete "/people/bulk_destroy", to: "superadmin#bulk_destroy_people", as: "bulk_destroy_people"
    delete "/people/suspicious/destroy_all", to: "superadmin#destroy_all_suspicious_people",
                                             as: "destroy_all_suspicious_people"
    get "/people/duplicates", to: "superadmin#duplicate_people", as: "duplicate_people"
    post "/people/duplicates/merge", to: "superadmin#merge_duplicate_people", as: "merge_duplicate_people"
    get "/people/:id", to: "superadmin#person_detail", as: "person_detail"
    delete "/people/:id", to: "superadmin#destroy_person", as: "destroy_person"
    post "/people/:id/merge", to: "superadmin#merge_person", as: "merge_person"
    get  "/organizations",      to: "superadmin#organizations_list",  as: "organizations_list"
    get  "/organizations/:id",  to: "superadmin#organization_detail", as: "organization_detail"
    delete "/organizations/:id", to: "superadmin#destroy_organization", as: "destroy_organization"
    patch "/organizations/:id/subscription", to: "superadmin#update_subscription", as: "organization_subscription"
    # A nonprofit's EIN, checked by hand against the IRS's list (1.6).
    patch "/organizations/:id/irs_list", to: "superadmin#update_irs_list", as: "organization_irs_list"
    get  "/organizations/:id/consolidate", to: "superadmin#organization_consolidation", as: "organization_consolidation"
    post "/organizations/:id/consolidate", to: "superadmin#organization_consolidation_execute", as: "organization_consolidation_execute"
    get  "/productions/:id/transfer", to: "superadmin#production_transfer", as: "production_transfer"
    post "/productions/:id/transfer", to: "superadmin#production_transfer_execute", as: "production_transfer_execute"
    get  "/storage",            to: "superadmin#storage",             as: "storage_monitor"
    post "/storage/cleanup_orphans", to: "superadmin#storage_cleanup_orphans", as: "storage_cleanup_orphans"
    post "/storage/cleanup_legacy",  to: "superadmin#storage_cleanup_legacy",  as: "storage_cleanup_legacy"
    post "/storage/migrate_keys",    to: "superadmin#storage_migrate_keys",    as: "storage_migrate_keys"
    post "/storage/cleanup_s3_orphans", to: "superadmin#storage_cleanup_s3_orphans", as: "storage_cleanup_s3_orphans"
    get  "/data",               to: "superadmin#data",                as: "data_monitor"
    get  "/profiles",           to: "superadmin#profiles",            as: "profiles_monitor"
    get  "/cache",              to: "superadmin#cache",               as: "cache_monitor"
    post "/cache/clear",        to: "superadmin#cache_clear",         as: "cache_clear"
    post "/cache/clear_pattern", to: "superadmin#cache_clear_pattern", as: "cache_clear_pattern"
    get  "/agreements",         to: "superadmin#agreements",          as: "agreements_monitor"
    patch "/agreements",        to: "superadmin#update_default_agreement"
    get  "/content_templates",    to: "superadmin#content_templates",     as: "content_templates"
    get  "/content_templates/new", to: "superadmin#content_template_new", as: "content_template_new"
    post "/content_templates",    to: "superadmin#content_template_create", as: "content_template_create"
    get  "/content_templates/export", to: "superadmin#content_template_export", as: "content_template_export"
    get  "/content_templates/import", to: "superadmin#content_template_import", as: "content_template_import"
    post "/content_templates/import", to: "superadmin#content_template_import"
    get  "/content_templates/:id/edit", to: "superadmin#content_template_edit", as: "content_template_edit"
    patch "/content_templates/:id", to: "superadmin#content_template_update", as: "content_template_update"
    delete "/content_templates/:id", to: "superadmin#content_template_destroy", as: "content_template_destroy"
    get  "/content_templates/:id/preview", to: "superadmin#content_template_preview", as: "content_template_preview"
    get  "/keys",               to: "superadmin#keys",                as: "keys_monitor"
    get  "/app_usage(/:section)", to: "superadmin#app_usage",        as: "app_usage"

    # Messages Monitor
    get    "/messages",         to: "superadmin#messages_list",       as: "messages_list"
    get    "/messages/:id",     to: "superadmin#message_detail",      as: "message_detail"
    delete "/messages/:id",     to: "superadmin#message_delete",      as: "message_delete"
    post   "/messages/:id/restore", to: "superadmin#message_restore", as: "message_restore"
    post   "/messages/:message_id/subscriptions/:id/mark_unread", to: "superadmin#subscription_mark_unread", as: "subscription_mark_unread"

    # Rake Tasks

    # Finances: CocoScout's money, every org's money, bills, and the Stripe check.
    get    "/finances",               to: "superadmin/finances#cocoscout",      as: "finances"
    # Profit: what CocoScout earned and spent for a period, and month by
    # month. Projections: where that's headed, with numbers to try.
    get    "/finances/profit",        to: "superadmin/finances#profit",         as: "finances_profit"
    get    "/finances/projections",   to: "superadmin/finances#projections",    as: "finances_projections"
    # Email: how much mail CocoScout sends against its Mailgun plan, and the
    # extra follower emails organizations have bought (MailVolume).
    get    "/finances/email",          to: "superadmin/email_volume#index", as: "finances_email"
    patch  "/finances/email",          to: "superadmin/email_volume#update"
    post   "/finances/email/packs/:id/give-back", to: "superadmin/email_volume#give_back", as: "finances_email_pack_give_back"
    # Newsletters: emails waiting for a look, and organizations whose
    # sending paused itself (NewsletterGuards).
    get    "/newsletters",                 to: "superadmin/newsletters#index",     as: "newsletters_waiting"
    post   "/newsletters/:id/let-send",    to: "superadmin/newsletters#let_send",  as: "newsletter_let_send"
    post   "/newsletters/:id/send-back",   to: "superadmin/newsletters#send_back", as: "newsletter_send_back"
    post   "/newsletters/resume/:organization_id", to: "superadmin/newsletters#resume", as: "newsletter_resume"
    # The Scouting Report: CocoScout's own newsletter to the people who run
    # organizations (newsletters plan, step 5). Written with the composer.
    get    "/scouting-report",                 to: "superadmin/scouting_reports#index",      as: "superadmin_scouting_reports"
    post   "/scouting-report",                 to: "superadmin/scouting_reports#create"
    patch  "/scouting-report/address",         to: "superadmin/scouting_reports#address",    as: "superadmin_scouting_report_address"
    get    "/scouting-report/:id",             to: "superadmin/scouting_reports#show",       as: "superadmin_scouting_report",            constraints: { id: /\d+/ }
    get    "/scouting-report/:id/edit",        to: "superadmin/scouting_reports#edit",       as: "edit_superadmin_scouting_report",       constraints: { id: /\d+/ }
    patch  "/scouting-report/:id",             to: "superadmin/scouting_reports#update",     constraints: { id: /\d+/ }
    delete "/scouting-report/:id",             to: "superadmin/scouting_reports#destroy",    constraints: { id: /\d+/ }
    post   "/scouting-report/:id/images",      to: "superadmin/scouting_reports#image",      as: "superadmin_scouting_report_images",     constraints: { id: /\d+/ }
    get    "/scouting-report/:id/preview",     to: "superadmin/scouting_reports#preview",    as: "superadmin_scouting_report_preview",    constraints: { id: /\d+/ }
    post   "/scouting-report/:id/test",        to: "superadmin/scouting_reports#test",       as: "superadmin_scouting_report_test",       constraints: { id: /\d+/ }
    get    "/scouting-report/:id/check",       to: "superadmin/scouting_reports#check",      as: "superadmin_scouting_report_check",      constraints: { id: /\d+/ }
    post   "/scouting-report/:id/deliver",     to: "superadmin/scouting_reports#deliver",    as: "superadmin_scouting_report_deliver",    constraints: { id: /\d+/ }
    post   "/scouting-report/:id/unschedule",  to: "superadmin/scouting_reports#unschedule", as: "superadmin_scouting_report_unschedule", constraints: { id: /\d+/ }
    # Shared venues: the ones that might be the same, the joins, and each
    # venue's own page. Only CocoScout corrects or joins them.
    get    "/venues",                   to: "superadmin/venues#index",        as: "superadmin_venues"
    get    "/venues/search",            to: "superadmin/venues#search",       as: "search_superadmin_venues"
    post   "/venues/pairs/:id/answer",  to: "superadmin/venues#answer",       as: "answer_superadmin_venue_pair", constraints: { id: /\d+/ }
    post   "/venues/joins/:id/undo",    to: "superadmin/venues#undo",         as: "undo_superadmin_venue_join",   constraints: { id: /\d+/ }
    post   "/venues/corrections/:id/done", to: "superadmin/venues#correction_done", as: "done_superadmin_venue_correction", constraints: { id: /\d+/ }
    post   "/venues/:id/join",          to: "superadmin/venues#join",         as: "join_superadmin_venue",        constraints: { id: /\d+/ }
    post   "/venues/:id/move",          to: "superadmin/venues#move",         as: "move_superadmin_venue",        constraints: { id: /\d+/ }
    get    "/venues/:id",               to: "superadmin/venues#show",         as: "superadmin_venue",             constraints: { id: /\d+/ }
    patch  "/venues/:id",               to: "superadmin/venues#update",       constraints: { id: /\d+/ }
    # What's new, written: the items and the launch pages they can open.
    get    "/whats-new",                to: "superadmin/whats_new#index",     as: "superadmin_whats_new"
    post   "/whats-new",                to: "superadmin/whats_new#create",    as: "create_superadmin_whats_new_item"
    get    "/whats-new/new",            to: "superadmin/whats_new#new",       as: "new_superadmin_whats_new_item"
    post   "/whats-new/preview",        to: "superadmin/whats_new#preview",   as: "superadmin_whats_new_preview"
    get    "/whats-new/:id/edit",       to: "superadmin/whats_new#edit",      as: "edit_superadmin_whats_new_item",      constraints: { id: /\d+/ }
    patch  "/whats-new/:id",            to: "superadmin/whats_new#update",    as: "superadmin_whats_new_item",           constraints: { id: /\d+/ }
    delete "/whats-new/:id",            to: "superadmin/whats_new#destroy",   constraints: { id: /\d+/ }
    post   "/whats-new/:id/take-down",  to: "superadmin/whats_new#take_down", as: "take_down_superadmin_whats_new_item", constraints: { id: /\d+/ }
    get    "/finances/costs",          to: "superadmin/costs#index",       as: "finances_costs"
    post   "/finances/costs",          to: "superadmin/costs#create"
    post   "/finances/costs/upload",   to: "superadmin/costs#upload",      as: "finances_costs_upload"
    post   "/finances/costs/confirm_all", to: "superadmin/costs#confirm_all", as: "finances_costs_confirm_all"
    get    "/finances/costs/export",   to: "superadmin/costs#export",      as: "finances_costs_export"
    get    "/finances/costs/receipts", to: "superadmin/costs#receipts",    as: "finances_costs_receipts"
    patch  "/finances/costs/:id",      to: "superadmin/costs#update",      as: "finances_cost"
    delete "/finances/costs/:id",      to: "superadmin/costs#destroy"
    get    "/finances/costs/:id/documents/:attachment_id", to: "superadmin/costs#document", as: "finances_cost_document"
    get    "/finances/organizations", to: "superadmin/finances#organizations",  as: "finances_organizations"
    get    "/finances/subscriptions", to: "superadmin/finances#subscriptions",  as: "finances_subscriptions"
    get    "/finances/stripe",        to: "superadmin/finances#stripe_check",   as: "finances_stripe_check"
    post   "/finances/stripe/check",  to: "superadmin/finances#run_check",      as: "finances_run_check"
    post   "/finances/stripe/lines/:id/explain", to: "superadmin/finances#explain_line", as: "finances_explain_line"
    post   "/finances/stripe/opening_difference", to: "superadmin/finances#opening_difference", as: "finances_opening_difference"
    get    "/finances/statements/:id", to: "superadmin/finances#statement", as: "finances_statement"
    get    "/finances/invoices/:id", to: "superadmin/finances#invoice", as: "finances_invoice"
    get    "/finances/months/:month", to: "superadmin/finances#month", as: "finances_month"
    post   "/finances/add_funds", to: "superadmin/finances#add_funds", as: "finances_add_funds"
    post   "/finances/withdraw", to: "superadmin/finances#withdraw", as: "finances_withdraw"
    # What the company's bank needs: its balance, the least to keep, and the
    # bills about to leave it, all typed in (BankMustMove).
    patch  "/finances/bank", to: "superadmin/company_bank#update", as: "finances_bank"
    post   "/finances/bank/bills", to: "superadmin/company_bank#save_bill", as: "finances_bank_bills"
    delete "/finances/bank/bills", to: "superadmin/company_bank#remove_bill"
    delete "/finances/bank/bills/:id/correction", to: "superadmin/company_bank#undo", as: "finances_bank_bill_undo"
    post   "/finances/bank/arrived/:id", to: "superadmin/company_bank#arrived", as: "finances_bank_arrived"
    delete "/finances/bank/arrived/:id", to: "superadmin/company_bank#not_arrived"
    post   "/finances/bills/give_back_all", to: "superadmin/finances#give_back_all", as: "finances_give_back_all"
    post   "/finances/bills/:id/give_back", to: "superadmin/finances#give_back", as: "finances_give_back"
    post   "/finances/orgs/:org_id/statements", to: "superadmin/finances#make_statement", as: "finances_make_statement"
    get    "/finances/orgs/:org_id",  to: "superadmin/finances#organization",   as: "finances_org_detail"
    # Course payments recorded by hand before payout runs (legacy).
    get    "/finances/orgs/:org_id/courses", to: "superadmin#finances_org_courses", as: "finances_org_courses"
    post   "/finances/orgs/:org_id/pay", to: "superadmin#finances_org_record_payment", as: "finances_org_record_payment"
    post   "/finances/orgs/:org_id/cash_adjustment", to: "superadmin#finances_cash_adjustment", as: "finances_cash_adjustment"
    get    "/finances/courses/:course_offering_id", to: "superadmin#finances_course_detail", as: "finances_course_detail"
    post   "/finances/courses/:course_offering_id/pay", to: "superadmin#finances_record_payment", as: "finances_record_payment"
    delete "/finances/payments/:id", to: "superadmin#finances_delete_payment", as: "finances_delete_payment"

    # Mics Finder moderation queues.
    get  "/mics",                             to: "superadmin/mics#index",              as: "mics_index"
    get  "/mics/queue",                       to: "superadmin/mics#queue",              as: "mics_queue"
    post "/mics/queue/:id/approve_submission", to: "superadmin/mics#approve_submission", as: "mics_approve_submission"
    post "/mics/queue/:id/reject_submission",  to: "superadmin/mics#reject_submission",  as: "mics_reject_submission"
    post "/mics/claims/:id/approve",           to: "superadmin/mics#approve_claim",      as: "mics_approve_claim"
    post "/mics/claims/:id/reject",            to: "superadmin/mics#reject_claim",       as: "mics_reject_claim"
    post "/mics/challenges/:id/resolve",       to: "superadmin/mics#resolve_challenge",  as: "mics_resolve_challenge"
    post "/mics/suggestions/:id/approve",      to: "superadmin/mics#approve_suggestion", as: "mics_approve_suggestion"
    post "/mics/suggestions/:id/reject",       to: "superadmin/mics#reject_suggestion",  as: "mics_reject_suggestion"
    post "/mics/hubs/:id/promote",             to: "superadmin/mics#promote_hub",        as: "mics_promote_hub"

    # Hub (city captain) management.
    get    "/mics/hubs",                       to: "superadmin/mics/hubs#index",   as: "mics_hubs"
    post   "/mics/hubs",                       to: "superadmin/mics/hubs#create",  as: "create_mics_hub"
    get    "/mics/hubs/:slug",                 to: "superadmin/mics/hubs#show",    as: "mics_hub", constraints: { slug: /[a-z0-9-]+/ }
    patch  "/mics/hubs/:slug",                 to: "superadmin/mics/hubs#update",  constraints: { slug: /[a-z0-9-]+/ }
    get    "/mics/hubs/:slug/editor_lookup",   to: "superadmin/mics/hubs#editor_lookup", as: "mics_hub_editor_lookup", constraints: { slug: /[a-z0-9-]+/ }
    post   "/mics/hubs/:slug/editors",         to: "superadmin/mics/hubs#add_editor", as: "mics_hub_add_editor", constraints: { slug: /[a-z0-9-]+/ }
    delete "/mics/hubs/:slug/editors/:user_id", to: "superadmin/mics/hubs#remove_editor", as: "mics_hub_remove_editor", constraints: { slug: /[a-z0-9-]+/ }
    post   "/mics/hubs/:slug/rollup_venues",   to: "superadmin/mics/hubs#rollup_venues", as: "mics_hub_rollup_venues", constraints: { slug: /[a-z0-9-]+/ }
  end

  # Pilot user setup (superadmins only)

  # Respond to an audition request
  # Writing into a contract's thread, from either side of the contract.
  post "/contracts/:contract_id/thread", to: "contract_threads#create", as: "contract_thread"
  get "/a/:token", to: "my/submit_audition_request#entry", as: "submit_audition_request"

  # Short URL for sign-up forms
  get "/s/:code", to: "sign_up_shortlink#show", as: "sign_up_shortlink"

  # Short URL for ticketing: a production's code (ShortLink), with a date as an
  # optional suffix (/t/K7M2P/oct-10).
  get "/t/:code(/:date)", to: "short_links#show", as: "short_link", constraints: { code: /[A-Za-z0-9]{4,12}/ }

  # The ticket sitemap (TicketSitemapsController): an index, and one sitemap
  # per organization that sells tickets. At the top level, so each may list
  # addresses anywhere under /tickets, and robots.txt names the index.
  get "/sitemap.xml",              to: "ticket_sitemaps#index",        as: "sitemap", defaults: { format: :xml }
  get "/sitemap-tickets-:org.xml", to: "ticket_sitemaps#organization", as: "ticket_sitemap", format: false,
      defaults: { format: :xml }, constraints: { org: /[a-z0-9][a-z0-9-]*/ }

  # Apple's web service for passes in Wallet: the addresses an iPhone calls to
  # keep a ticket's pass current (AppleWalletServiceController). Apple sets
  # their shape; every pass names /wallet/apple.
  scope "/wallet/apple", format: false, constraints: { pass_type: %r{[^/]+}, device: %r{[^/]+}, serial: %r{[^/]+} } do
    get    "/", to: "apple_wallet_service#root", as: "apple_wallet_service"
    post   "v1/devices/:device/registrations/:pass_type/:serial", to: "apple_wallet_service#register"
    delete "v1/devices/:device/registrations/:pass_type/:serial", to: "apple_wallet_service#unregister"
    get    "v1/devices/:device/registrations/:pass_type",         to: "apple_wallet_service#updated"
    get    "v1/passes/:pass_type/:serial",                        to: "apple_wallet_service#latest"
    post   "v1/log",                                              to: "apple_wallet_service#log"
  end

  # CocoScout Ticketing: the public box office (no sign-in). Orders, checkout
  # and ticket links come first so an org's address can never shadow them
  # (they're also reserved slugs). /t/CODE is the short link (ShortLinksController).
  scope "/tickets", as: "tickets" do
    # The widget a theater puts on its own website, and the pages it frames.
    get  "embed.js",                   to: "ticket_embeds#script",    as: "embed_script", format: false
    get  "embed/:org/:event.json",     to: "ticket_embeds#feed",      as: "embed_feed", format: false, defaults: { format: "json" }
    get  "embed/:org/:event/about.json", to: "ticket_embeds#about",   as: "embed_about", format: false, defaults: { format: "json" }
    get  "embed/:org.json",            to: "ticket_embeds#about_all", as: "embed_about_all", format: false, defaults: { format: "json" }
    get  "embed/:org",                 to: "tickets#box_office",      as: "embed_box_office", defaults: { embed: "1" }
    get  "embed/:org/:event",          to: "tickets#event",           as: "embed_event", defaults: { embed: "1" }
    get  "orders/:token",              to: "ticket_orders#show",      as: "order"
    get  "orders/:token/receipt",      to: "ticket_orders#receipt",   as: "order_receipt"
    get  "orders/:token/calendar",     to: "ticket_orders#calendar",  as: "order_calendar"
    get  "orders/:token/pdf",          to: "ticket_orders#pdf",       as: "order_pdf"
    post "orders/:token/resend",       to: "ticket_orders#resend",    as: "order_resend"
    get  "orders/:token/reminders",    to: "ticket_orders#reminders", as: "order_reminders"
    post "orders/:token/reminders/stop", to: "ticket_orders#stop_reminders", as: "order_stop_reminders"
    # Transferring tickets (1.7): a buyer transfers one ticket from their order page, and
    # whoever received tickets has a page of their own (TicketTransfersController).
    post "orders/:token/transfers",    to: "ticket_transfers#create", as: "order_transfers"
    get  "my-tickets/:token",          to: "ticket_transfers#show",     as: "transferred"
    get  "my-tickets/:token/pdf",      to: "ticket_transfers#pdf",      as: "transferred_pdf"
    get  "my-tickets/:token/calendar", to: "ticket_transfers#calendar", as: "transferred_calendar"
    # Add to Apple Wallet and Add to Google Wallet, for an order and for one ticket (WalletPassesController).
    get  "orders/:token/wallet/apple",  to: "wallet_passes#order_apple",  as: "order_wallet_apple"
    get  "orders/:token/wallet/google", to: "wallet_passes#order_google", as: "order_wallet_google"
    get  "v/:code/wallet/apple",        to: "wallet_passes#ticket_apple",  as: "ticket_wallet_apple"
    get  "v/:code/wallet/google",       to: "wallet_passes#ticket_google", as: "ticket_wallet_google"
    # A test key's checkout link: a sample page that needs no order (Api::SampleCheckout).
    get  "checkout/sample/:token",      to: "ticket_sample_checkouts#show", as: "sample_checkout"
    get  "checkout/sample/:token/done", to: "ticket_sample_checkouts#done", as: "sample_checkout_done"
    get  "checkout/:token",            to: "ticket_checkouts#show",   as: "checkout"
    post "checkout/:token/pay",        to: "ticket_checkouts#pay",    as: "checkout_pay"
    get  "checkout/:token/done",       to: "ticket_checkouts#done",   as: "checkout_done"
    get  "checkout/:token/hold",       to: "ticket_checkouts#hold",   as: "checkout_hold", defaults: { format: :json }
    patch "checkout/:token/items",     to: "ticket_checkouts#items",  as: "checkout_items", defaults: { format: :json }
    patch "checkout/:token/donation",  to: "ticket_checkouts#donation", as: "checkout_donation", defaults: { format: :json }
    patch "checkout/:token/amount",    to: "ticket_checkouts#amount", as: "checkout_amount", defaults: { format: :json }
    post   "checkout/:token/gift-certificate", to: "ticket_checkouts#apply_gift_certificate",  as: "checkout_gift_certificate", defaults: { format: :json }
    delete "checkout/:token/gift-certificate", to: "ticket_checkouts#remove_gift_certificate", defaults: { format: :json }
    get  "v/:code",                    to: "tickets#ticket",          as: "ticket"
    # Credit passes: paying for them (no seats, so no show to key it by), and
    # each holder's page where credits become tickets.
    get  "pass-checkout/:token",       to: "ticket_pass_purchases#show", as: "pass_purchase"
    post "pass-checkout/:token/pay",   to: "ticket_pass_purchases#pay",  as: "pass_purchase_pay"
    get  "pass-checkout/:token/done",  to: "ticket_pass_purchases#done", as: "pass_purchase_done"
    get  "my-pass/:token",             to: "ticket_pass_holdings#show",  as: "pass_holding"
    post "my-pass/:token/use",         to: "ticket_pass_holdings#use",   as: "pass_holding_use"
    # Memberships (advanced ticketing §2b): paying for one, and the member's own card.
    get  "membership-checkout/:token",      to: "ticket_membership_purchases#show", as: "membership_purchase"
    post "membership-checkout/:token/pay",  to: "ticket_membership_purchases#pay",  as: "membership_purchase_pay"
    get  "membership-checkout/:token/done", to: "ticket_membership_purchases#done", as: "membership_purchase_done"
    get  "my-membership/:token",            to: "ticket_memberships#show",          as: "membership"
    get  "my-subscription/:token",          to: "ticket_subscriptions#show",        as: "subscription"
    post "my-subscription/:token/renew",    to: "ticket_subscriptions#renew",       as: "subscription_renew"
    # While renewal is open, a note to the box office requesting other seats.
    post "my-subscription/:token/request-seats", to: "ticket_subscriptions#request_seats", as: "subscription_request_seats"
    # A subscriber who chooses their dates: one date of a production, and their seats on it.
    get  "my-subscription/:token/choose/:listing_id", to: "ticket_subscriptions#choose", as: "subscription_choose"
    post "my-subscription/:token/choose/:listing_id", to: "ticket_subscriptions#take"
    post "my-membership/:token/renew",      to: "ticket_memberships#renew",         as: "membership_renew"
    # The waitlist (advanced ticketing plan §7b): join from a sold-out date; a place on the list has its own page.
    get    "waitlist/:token",          to: "ticket_waitlists#show",   as: "waitlist"
    # A group's page (advanced ticketing §3): the invoice, paying, names, tickets.
    get    "group/:token",             to: "ticket_groups#show",      as: "group"
    patch  "group/:token/names",       to: "ticket_groups#names",     as: "group_names"
    delete "waitlist/:token",          to: "ticket_waitlists#destroy"
    # Donations (Tim, 2026-12-08): a donation by itself is a checkout with no
    # show; given, it has a thank-you page of its own. The organization's
    # donation page is /tickets/<org>/give.
    get   "donation-checkout/:token",          to: "ticket_donation_purchases#show",     as: "donation_purchase"
    patch "donation-checkout/:token/donation", to: "ticket_donation_purchases#donation", as: "donation_purchase_donation", defaults: { format: :json }
    post  "donation-checkout/:token/pay",      to: "ticket_donation_purchases#pay",      as: "donation_purchase_pay"
    get   "donation-checkout/:token/done",     to: "ticket_donation_purchases#done",     as: "donation_purchase_done"
    get   "donation/:token",                   to: "ticket_donations#show",              as: "donation"
    # A monthly donation's own page, from any receipt: what's given, and Stop giving monthly.
    get   "monthly-donation/:token",           to: "ticket_monthly_donations#show",      as: "monthly_donation"
    post  "monthly-donation/:token/stop",      to: "ticket_monthly_donations#stop",      as: "stop_monthly_donation"
    get  ":org",                       to: "tickets#box_office",      as: "box_office"
    get  ":org/give",                  to: "ticket_giving#show",      as: "give"
    post ":org/give",                  to: "ticket_giving#create"
    # The Follow box on an organization's ticket page (TicketPageFollow).
    post ":org/follow",                to: "ticket_page_follows#create", as: "page_follow"
    # The members page (advanced ticketing §2b): join, or sign in with an emailed code.
    # Your account (1.7): a buyer's own page, signed in to with an emailed code.
    get    ":org/account",             to: "ticket_accounts#show",    as: "account"
    post   ":org/account/code",        to: "ticket_accounts#code",    as: "account_code"
    post   ":org/account/verify",      to: "ticket_accounts#verify",  as: "account_verify"
    delete ":org/account/session",     to: "ticket_accounts#signout", as: "account_signout"
    post   ":org/account/plans/:token/stop", to: "ticket_accounts#stop_plan", as: "account_stop_plan"
    post   ":org/account/plans/:token/pay-rest", to: "ticket_accounts#pay_rest", as: "account_pay_rest"
    post   ":org/account/plans/:token/remove-card", to: "ticket_accounts#remove_card", as: "account_remove_card"
    post   ":org/account/card",        to: "ticket_accounts#card",    as: "account_card"
    get    ":org/account/card/done",   to: "ticket_accounts#card_done", as: "account_card_done"
    get    ":org/members",             to: "ticket_members#show",     as: "members"
    post   ":org/members/join",        to: "ticket_members#join",     as: "members_join"
    post   ":org/members/code",        to: "ticket_members#code",     as: "members_code"
    post   ":org/members/verify",      to: "ticket_members#verify",   as: "members_verify"
    delete ":org/members/session",     to: "ticket_members#signout",  as: "members_signout"
    # A room's access guide (accessibility plan §4).
    get  ":org/access/:room",          to: "ticket_access_guides#show", as: "access_guide"
    # A pass: several shows sold together (TicketPass).
    get  ":org/passes/:pass",          to: "ticket_passes#show",      as: "pass"
    post ":org/passes/:pass/checkout", to: "ticket_passes#checkout",  as: "pass_checkout"
    # A date's page by its slug, or a production's page by its public key
    # (never an internal id).
    get  ":org/:event",                to: "tickets#event",           as: "event"
    post ":org/:event/checkout",       to: "ticket_checkouts#create", as: "start_checkout"
    post ":org/:event/waitlist",       to: "ticket_waitlists#create", as: "join_waitlist"
  end

  # The door on show night: check-in and door sales, for managers and anyone a
  # theater granted door access (Ticketing settings → Door access).
  # A producer accepting a share of a show's ticket sales.
  get  "/ticket-sales/invitations/:token", to: "ticket_sales_invitations#show",   as: "ticket_sales_invitation"
  post "/ticket-sales/invitations/:token", to: "ticket_sales_invitations#accept", as: "ticket_sales_invitation_accept"
  get  "/door/invitations/:token",        to: "door_invitations#show",   as: "door_invitation"
  post "/door/invitations/:token",        to: "door_invitations#accept", as: "door_invitation_accept"
  get  "/door",                           to: "door#index",          as: "door_index"
  # Tap to Pay on iPhone's own page in the app (Apple 3.6, 4.3), and the
  # connection token the app warms Terminal up with before any sale.
  get  "/door/tap-to-pay",                to: "door#tap_to_pay",     as: "door_tap_to_pay"
  get  "/door/tap-to-pay/connection-token", to: "door#tap_to_pay_token", as: "door_tap_to_pay_token"
  get  "/door/:listing_id",               to: "door#show",           as: "door"
  post "/door/:listing_id/check-in",      to: "door#check_in",       as: "door_check_in"
  post "/door/:listing_id/check-in-order", to: "door#check_in_order", as: "door_check_in_order"
  post "/door/:listing_id/undo",          to: "door#undo",           as: "door_undo"
  post "/door/:listing_id/uncheck",       to: "door#uncheck",        as: "door_uncheck"
  get  "/door/:listing_id/party/:order_id", to: "door#party",        as: "door_party"
  get  "/door/:listing_id/search",        to: "door#search",         as: "door_search"
  get  "/door/:listing_id/list",          to: "door#list",           as: "door_list"
  get  "/door/:listing_id/stats",         to: "door#stats",          as: "door_stats"
  # Working the door with no connection: the guest list the page saves on
  # the phone (all of it, or what changed since a time), and the actions the
  # phone took meanwhile, sent once it is back.
  get  "/door/:listing_id/guest-list",    to: "door#guest_list",     as: "door_guest_list", defaults: { format: :json }
  post "/door/:listing_id/actions",       to: "door#apply_actions",  as: "door_actions", defaults: { format: :json }
  post "/door/:listing_id/sell",          to: "door#sell",           as: "door_sell"
  # Scan to pay with no connection: the link the phone made, opened on the
  # buyer's own phone (DoorPay). No sign-in.
  get  "/door/:listing_id/pay",           to: "door_pays#show",      as: "door_pay"
  post "/door/:listing_id/use-pass",      to: "door#use_pass",       as: "door_use_pass"
  post "/door/:listing_id/items/:item_id/fulfill", to: "door#fulfill", as: "door_fulfill"
  get  "/door/:listing_id/deliveries",    to: "door#deliveries",     as: "door_deliveries"
  get  "/door/:listing_id/card/:token",   to: "door#card",           as: "door_card"
  get  "/door/:listing_id/card/:token/status", to: "door#card_status", as: "door_card_status"
  post "/door/:listing_id/card/:token/cancel", to: "door#card_cancel", as: "door_card_cancel"
  # Tap to Pay on the door phone (the app only; TapToPay).
  get  "/door/:listing_id/tap/connection-token", to: "door#tap_connection_token", as: "door_tap_connection_token"
  get  "/door/:listing_id/tap/:token",        to: "door#tap",            as: "door_tap"
  post "/door/:listing_id/tap/:token/settle", to: "door#tap_settle",     as: "door_tap_settle"
  post "/door/:listing_id/tap/:token/fees",   to: "door#tap_fees",       as: "door_tap_fees"

  # Short URL for course registrations
  get "/c/:code", to: "course_shortlink#show", as: "course_shortlink"

  # A course's own page, which stays up between runs, and a person's place
  # on a run's waitlist or the course's next run list (CourseWaitlist).
  get    "/course-list/:token", to: "course_pages#place", as: "course_place"
  delete "/course-list/:token", to: "course_pages#leave"
  get    "/course/:key",        to: "course_pages#show",  as: "course_page"
  post   "/course/:key/list",   to: "course_pages#join",  as: "course_page_join"

  # Selection interface (under manage namespace)
  scope "/select" do
    get  "/organization",        to: "manage/select#organization",     as: "select_organization"
    post "/organization",        to: "manage/select#set_organization", as: "set_organization"
    # The organization menu as a page: the apps open it as a sheet from the
    # production-mode row (the website draws the same items in place).
    get  "/organization/menu",   to: "manage/select#menu",             as: "organization_menu"
  end

  # Talent-facing interface
  namespace :my do
    get   "/",                              to: "dashboard#index",          as: "dashboard"
    # Ticket sales a theater shares with a producer or performer: read-only.
    # The old addresses of a date's ticket sales (a list, and a page per
    # listing), kept only so links already sent land somewhere: the date's
    # page is under its show now (shows/:id/tickets, below). No page here.
    get   "/ticket-sales",                  to: redirect("/my/shows")
    get   "/ticket-sales/:id",              to: "ticket_sales#moved"

    # Slim account screen for the mobile app. Routes /my/account → AccountsController#show.
    get   "/account",                       to: "accounts#show",            as: "account"

    # Messages
    resources :messages, only: [ :index, :show ] do
      member do
        get :open
        post :archive
        post :unarchive
        post :mark_unread
        post :reply
        post :mute
        post :unmute
        post "react/:emoji", action: :react, as: :react
        post :vote_poll
        post :close_poll
        delete :destroy
      end
      collection do
        post :mark_all_read
        get "production/:production_id", action: :production, as: :production
        get "production/:production_id/:id", action: :show, as: :production_message
      end
    end

    # Profile management
    resources :profiles, only: [ :index, :new, :create ]

    # Productions
    # Documents shared with this person across productions/talent pools.
    get    "/documents",                    to: "documents#index",          as: "documents"
    get    "/documents/:id",                to: "documents#show",           as: "document"

    # Contracts held by this person (as a contractor's backing Person).
    get    "/contracts",                    to: "contracts#index",          as: "contracts"
    # My Followers: mailing lists shared through a contract (SharedFollowers).
    get    "/followers",                    to: "followers#index",          as: "followers"
    get    "/followers/:id/download",       to: "followers#download",       as: "followers_download"
    # Case 2: the contractor self-reports their own ticket sales.
    get    "/contracts/:id/report-sales",   to: "contracts#report_sales",   as: "report_contract_sales"
    patch  "/contracts/:id/report-sales",   to: "contracts#save_sales_report"
    # The contractor asks the organization about one of the contract's dates:
    # move it, cancel it, add one, or a question (ContractDateRequests).
    get    "/contracts/:id/ask",                         to: "contract_date_requests#new",      as: "ask_contract_date"
    post   "/contracts/:id/ask",                         to: "contract_date_requests#create"
    delete "/contracts/:id/ask/:request_id",             to: "contract_date_requests#withdraw", as: "contract_date_request"
    # Someone on the contract adds the images and words the organization
    # asked for, signed in, with no link (Tim, 2026-11-19).
    get    "/contracts/:id/assets",                      to: "contract_assets#show",      as: "contract_assets"
    post   "/contracts/:id/assets/files",                to: "contract_assets#upload",    as: "contract_assets_upload"
    patch  "/contracts/:id/assets/text/:spec_id",        to: "contract_assets#save_text", as: "contract_assets_text"
    patch  "/contracts/:id/ask/:request_id/dismiss",     to: "contract_date_requests#dismiss",  as: "dismiss_contract_date_request"
    # Every contract of theirs that lives nowhere yet, where each would go,
    # and one button (My::ContractPlacementsController). Before the
    # "/contracts/:id" routes, which would read "place" as an id.
    get    "/contracts/place",                           to: "contract_placements#show",        as: "place_contracts"
    post   "/contracts/place",                           to: "contract_placements#create"
    patch  "/contracts/place/not_now",                   to: "contract_placements#not_now",     as: "place_contracts_not_now"
    # The contractor connects the contract to an organization of their own
    # (ContractConnections): what it does, which production, how the dates
    # line up, what the other side gets, then the request.
    get    "/contracts/:id/connect",                     to: "contract_connections#start",      as: "connect_contract"
    get    "/contracts/:id/connect/production",          to: "contract_connections#production", as: "connect_contract_production"
    get    "/contracts/:id/connect/dates",               to: "contract_connections#dates",      as: "connect_contract_dates"
    get    "/contracts/:id/connect/review",              to: "contract_connections#review",     as: "connect_contract_review"
    post   "/contracts/:id/connect",                     to: "contract_connections#create"
    delete "/contracts/:id/connect",                     to: "contract_connections#withdraw"
    patch  "/contracts/:id/connect/dismiss",             to: "contract_connections#dismiss",    as: "dismiss_contract_connection"
    patch  "/contracts/:id/connect/not_now",             to: "contract_connections#not_now",    as: "contract_connection_not_now"
    # One contract, on a page of its own (Tim, 2026-12-05). After every
    # other /contracts/... address, "place" among them.
    get    "/contracts/:id",                             to: "contracts#show",                  as: "contract", constraints: { id: /\d+/ }

    get    "/productions",                  to: "productions#index",        as: "productions"
    get    "/productions/:id",              to: "productions#show",         as: "production"
    get    "/productions/:id/agreement",    to: "productions#agreement",    as: "production_agreement"
    post   "/productions/:id/sign_agreement", to: "productions#sign_agreement", as: "sign_production_agreement"
    resources :productions, only: [] do
      resources :production_messages, only: [ :create ]
    end
    get    "/productions/:production_id/messages", to: "messages#index", as: "production_messages_index"
    delete "/productions/:id/leave",        to: "productions#leave",        as: "leave_production"

    post   "/direct_messages",              to: "direct_messages#create",   as: "direct_messages"

    get   "/courses",                       to: "courses#index",            as: "courses"
    get   "/courses/directory",               to: "courses#directory",        as: "courses_directory"
    get   "/courses/:id",                   to: "courses#show",             as: "course"
    get   "/shows",                         to: "shows#index",              as: "shows"
    get   "/shows/:id",                     to: "shows#show",              as: "show"
    patch "/shows/:id/access_need",         to: "shows#access_need",       as: "show_access_need"
    # One date's ticket sales for someone it's shared with or who is on its
    # contract: a sub-page of the show, reached from the show's own page
    # (Tim, 2026-11-17). There is no list of them.
    get   "/shows/:id/tickets",             to: "ticket_sales#show",        as: "show_tickets"
    patch "/shows/:id/tickets/daily-email", to: "ticket_sales#daily_email", as: "show_tickets_daily_email"
    post  "/shows/:id/tickets/comps",       to: "ticket_sales#create_comp", as: "show_ticket_comps"
    post  "/shows/:id/tickets/comps/preview", to: "ticket_sales#preview_comps", as: "show_ticket_comps_preview"
    delete "/shows/:id/tickets/comps/:order_id", to: "ticket_sales#remove_comp", as: "remove_show_ticket_comp"
    post "/shows/:id/tickets/comp-request", to: "ticket_sales#request_comps", as: "show_ticket_comp_request"
    delete "/shows/:id/tickets/comp-request", to: "ticket_sales#withdraw_comp_request", as: "withdraw_show_ticket_comp_request"
    patch "/shows/:id/tickets/comps/:order_id", to: "ticket_sales#update_comp", as: "show_ticket_comp"
    post  "/shows/:show_id/reclaim_vacancy/:vacancy_id", to: "shows#reclaim_vacancy", as: "reclaim_vacancy"

    # House staffing shifts the user has been assigned to.
    get   "/shifts",                        to: "shifts#index",             as: "shifts"
    post  "/shifts/:id/cant-make-it",       to: "shifts#decline",           as: "decline_shift"
    post  "/shifts/:id/undo-cant-make-it",  to: "shifts#undo_decline",      as: "undo_decline_shift"

    # When house staff can work: their usual week, and dates that differ from it.
    get    "/shifts/availability",            to: "work_availability#show",              as: "work_availability"
    post   "/shifts/availability",            to: "work_availability#save"
    delete "/shifts/availability/dates",      to: "work_availability#destroy_dates",     as: "work_availability_dates"
    post   "/shifts/availability/confirm",    to: "work_availability#confirm",           as: "confirm_work_availability"

    # Timekeeping: confirm/adjust worked hours and log ad-hoc time from My Shifts.
    post   "/time-entries",                 to: "time_entries#create",          as: "time_entries"
    patch  "/time-entries/:id",             to: "time_entries#update",          as: "time_entry"
    delete "/time-entries/:id",             to: "time_entries#destroy"

    # Inline profile-completion updates from the dashboard panel (talent-pool nudge).
    patch "/profile_completion/contact",  to: "profile_completion#update_contact",  as: "profile_completion_contact"
    patch "/profile_completion/headshot", to: "profile_completion#update_headshot", as: "profile_completion_headshot"

    # My Tasks (consolidated: availability + sign-ups + questionnaires)
    get   "/tasks",                         to: "tasks#index",          as: "tasks"
    post  "/tasks/signup/:show_id",         to: "tasks#sign_up",        as: "task_sign_up"
    post  "/tasks/decline/:show_id",        to: "tasks#decline_signup", as: "task_decline_signup"

    # Legacy path — the iOS app deep-links /my/requests; keep this redirect forever.
    get   "/requests",                      to: redirect("/my/tasks"),  as: "requests"

    # Legacy availability routes - redirect index to My Tasks, keep update for existing forms
    get   "/availability",                  to: redirect("/my/tasks"), as: "availability"
    get   "/availability/calendar",         to: "availability#calendar",    as: "availability_calendar"
    patch "/availability/:show_id",         to: "availability#update",      as: "update_availability"
    patch "/availability/:show_id/note",    to: "availability#update_note",  as: "update_availability_note"
    patch "/audition_availability/:session_id", to: "availability#update_audition_session", as: "update_audition_availability"
    get   "/auditions",                     to: "auditions#index",          as: "auditions"
    get   "/auditions/directory",           to: "auditions#directory",      as: "auditions_directory"
    # An audition's id is a number; anything else after /auditions/ is an
    # audition link's token (the redirect to /a/:token below).
    get   "/auditions/:id",                 to: "auditions#show",           as: "audition", constraints: { id: /\d+/ }
    post  "/auditions/:id/accept",          to: "auditions#accept",         as: "accept_audition"
    post  "/auditions/:id/decline",         to: "auditions#decline",        as: "decline_audition"
    post  "/auditions/:id/cancel",          to: "auditions#cancel",         as: "cancel_audition"
    get   "/signups",                       to: redirect("/my/tasks"), as: "sign_ups"
    get   "/questionnaires",                to: redirect("/my/tasks"), as: "questionnaires"

    scope "/auditions/:token" do
      get "/", to: redirect { |params, _req| "/a/#{params[:token]}" }
      get "/form", to: "submit_audition_request#form", as: "submit_audition_request_form"
      post "/form", to: "submit_audition_request#submitform", as: "submit_submit_audition_request_form"
      get "/success", to: "submit_audition_request#success", as: "submit_audition_request_success"
      get "/inactive", to: "submit_audition_request#inactive", as: "submit_audition_request_inactive"
    end

    scope "/questionnaires/:token" do
      get "/form", to: "questionnaires#form", as: "questionnaire_form"
      post "/form", to: "questionnaires#submitform", as: "submit_questionnaire_form"
      get "/success", to: "questionnaires#success", as: "questionnaire_success"
      get "/inactive", to: "questionnaires#inactive", as: "questionnaire_inactive"
    end

    # Course registration (public-facing)
    scope "/courses/:code" do
      get "/register", to: "course_registrations#entry",    as: "course_entry"
      get "/details",  to: "course_registrations#show",     as: "course_show"
      # Paying on our own page: hold the spot, the checkout page, pay, done.
      post "/checkout",             to: "course_checkouts#create", as: "course_checkout"
      get  "/checkout/:token",      to: "course_checkouts#show",   as: "course_checkout_show"
      post "/checkout/:token/pay",  to: "course_checkouts#pay",    as: "course_checkout_pay"
      post "/checkout/:token/amount", to: "course_checkouts#amount", as: "course_checkout_amount"
      post "/checkout/:token/plan", to: "course_checkouts#plan", as: "course_checkout_plan"
      post "/checkout/:token/card", to: "course_checkouts#card", as: "course_checkout_card"
      get  "/checkout/:token/card/done", to: "course_checkouts#card_done", as: "course_checkout_card_done"
      get  "/checkout/:token/done", to: "course_checkouts#done",   as: "course_checkout_done"
      get  "/checkout/:token/requested", to: "course_checkouts#requested", as: "course_checkout_requested"
      get "/success",  to: "course_registrations#success",  as: "course_success"
      get "/calendar", to: "course_registrations#calendar", as: "course_calendar"
      post "/resend",  to: "course_registrations#resend",   as: "course_resend"
      get "/inactive", to: "course_registrations#inactive", as: "course_inactive"
    end

    # Sign-up forms (public-facing)
    scope "/signups/:code" do
      get "/", to: "sign_ups#entry", as: "sign_up_entry"
      get "/form", to: "sign_ups#form", as: "sign_up_form"
      post "/form", to: "sign_ups#submit_form", as: "submit_sign_up_form"
      get "/success", to: "sign_ups#success", as: "sign_up_success"
      post "/change-slot", to: "sign_ups#change_slot", as: "change_sign_up_slot"
      post "/cancel", to: "sign_ups#cancel_registration", as: "cancel_sign_up_registration"
      get "/inactive", to: "sign_ups#inactive", as: "sign_up_inactive"
      get "/calendar", to: "sign_ups#calendar", as: "sign_up_calendar"
      get "/reminder", to: "sign_ups#reminder", as: "sign_up_reminder"
      # Slot locking (60-second hold while user completes registration)
      post "/lock/:slot_id", to: "sign_ups#lock_slot", as: "lock_sign_up_slot"
      delete "/lock/:slot_id", to: "sign_ups#unlock_slot", as: "unlock_sign_up_slot"
      post "/unlock/:slot_id", to: "sign_ups#unlock_slot", as: "beacon_unlock_sign_up_slot" # For sendBeacon on page unload
      get "/locks", to: "sign_ups#slot_locks", as: "sign_up_slot_locks"
    end

    # Staff onboarding welcome page (where the invite email lands).
    get  "/onboarding/:organization_id",             to: "onboarding#show",        as: "onboarding"
    post "/onboarding/:organization_id/acknowledge", to: "onboarding#acknowledge", as: "acknowledge_onboarding"
    post "/staff-agreement/:organization_id/sign",   to: "staff_agreements#sign",   as: "sign_staff_agreement"
    # The W-9 someone gives each organization that pays them, and their page
    # about the year with that organization (what it's paid them, the 1099 line).
    get  "/tax-forms/:organization_id",              to: "tax_forms#year",         as: "tax_year"
    get  "/tax-forms/:organization_id/w9",           to: "tax_forms#w9",           as: "w9"
    post "/tax-forms/:organization_id/w9",           to: "tax_forms#submit_w9"
    get  "/tax-forms/:organization_id/w9/copy",      to: "tax_forms#w9_copy",      as: "w9_copy"
    get  "/tax-forms/:organization_id/1099/:tax_year", to: "tax_forms#form_1099", as: "form_1099"

    # The iOS app's push notifications for this phone: on, or off.
    post   "/push-token",                        to: "push_tokens#create",                 as: "push_token"
    delete "/push-token",                        to: "push_tokens#destroy"

    # Payments (for talent to connect a bank and view payout history)
    get    "/payments",                          to: "payments#index",                     as: "payments"
    get    "/payments/setup",                    to: "payments#setup",                     as: "payments_setup"
    # Stripe Connect bank onboarding (get paid directly to your bank).
    post   "/payments/connect",                  to: "payments#connect_bank",              as: "payments_connect_bank"
    get    "/payments/connect/return",           to: "payments#connect_return",            as: "payments_connect_return"
    get    "/payments/connect/refresh",          to: "payments#connect_refresh",           as: "payments_connect_refresh"
    # Receipt for one payment: a payout-run deposit ("run"), a show payout paid
    # outside CocoScout ("show"), or staffing hours settled offline ("hours").
    get    "/payments/receipt/:kind/:id",        to: "payments#receipt",                   as: "payment_receipt"
    # A stipend's report: what they did in the period, sent from My Payments.
    get    "/stipend-reports/:id",               to: "stipend_reports#edit",               as: "stipend_report"
    patch  "/stipend-reports/:id",               to: "stipend_reports#update"

    # Sync my calendar (Tim, 2026-12-10): a person's CocoScout dates on
    # their own Google calendar, and a private link for Apple Calendar,
    # Outlook, and others. Reached from Home and wherever a calendar or a
    # date is shown; never in the My nav.
    get    "/calendar-sync",             to: "calendar_sync#show",       as: "calendar_sync"
    patch  "/calendar-sync",             to: "calendar_sync#update"
    post   "/calendar-sync/google",      to: "calendar_sync#connect",    as: "connect_calendar_sync"
    post   "/calendar-sync/google/sync", to: "calendar_sync#sync",       as: "sync_calendar_sync"
    delete "/calendar-sync/google",      to: "calendar_sync#disconnect"
    post   "/calendar-sync/link",        to: "calendar_sync#new_link",   as: "new_link_calendar_sync"
  end

  # Sync my calendar's private link: what a calendar outside CocoScout
  # subscribes to. No sign-in; the token in the address is the key.
  get "/calendar/:token", to: "calendar_feeds#show", as: "calendar_feed", constraints: { format: "ics" }

  # Google sends a person connecting their own calendar back to the address
  # the organization's integration already registered with Google, so
  # nothing new has to be set up there. A sign-in this browser started from
  # Sync my calendar (the state matches) is answered by it; every other one
  # falls through to manage/google_calendar#callback as before.
  get "/manage/integrations/google_calendar/callback", to: "my/calendar_sync#callback",
      constraints: ->(request) { My::CalendarSyncController.started?(request) }

  # Adding a place: the venues a name finds, and whether an address is right.
  get  "/venues/search", to: "venues#search", as: "search_venues"
  post "/venues/check",  to: "venues#check",  as: "check_venue"

  # What's new: the list, kept for good, and the launch pages (LaunchPage).
  get  "/whats-new",             to: "whats_new#index",   as: "whats_new"
  get  "/whats-new/:id/open",    to: "whats_new#open",    as: "open_whats_new",    constraints: { id: /\d+/ }
  post "/whats-new/:id/dismiss", to: "whats_new#dismiss", as: "dismiss_whats_new", constraints: { id: /\d+/ }
  get  "/whats-new/:page",       to: "whats_new#page",    as: "launch_page",       constraints: { page: /[a-z-]+/ }

  # Management interface
  # Dismissible intro guides (shared/_intro_guide) — root-level because they
  # render on both the manage side and the talent dashboard.
  post "/guides/:key/dismiss", to: "guides#dismiss", as: "guide_dismiss", constraints: { key: /[a-z_]+/ }

  namespace :manage do
    # A production team's view of its ticket sales (not under /manage/ticketing:
    # the module is the organization's managers'; this is by role).
    get    "/productions/:production_id/sales",           to: "production_sales#index",       as: "production_sales"
    get    "/productions/:production_id/sales/:id",       to: "production_sales#show",        as: "production_sale"
    post   "/productions/:production_id/sales/:id/comps", to: "production_sales#create_comp", as: "production_sale_comps"
    post   "/productions/:production_id/sales/:id/comps/preview", to: "production_sales#preview_comps", as: "production_sale_comps_preview"
    patch  "/productions/:production_id/sales/:id/comps/:order_id", to: "production_sales#update_comp", as: "production_sale_comp"
    delete "/productions/:production_id/sales/:id/comps/:order_id", to: "production_sales#remove_comp", as: "remove_production_sale_comp"
    post   "/productions/:production_id/sales/:id/comp-request", to: "production_sales#request_comps", as: "production_sale_comp_request"
    delete "/productions/:production_id/sales/:id/comp-request", to: "production_sales#withdraw_comp_request", as: "withdraw_production_sale_comp_request"
    get "/",                              to: "manage#index"

    # Connections: other organizations' contracts connected to this one, as
    # the contractor's own organization (ContractConnections). Free, for
    # owners and managers.
    get   "/connections",                 to: "connections#index",       as: "connections"
    # One contract's settings, opened from its card in Contracts.
    get   "/connections/:id",             to: "connections#show"
    patch "/connections/:id",             to: "connections#update",      as: "connection"
    post  "/connections/:id/remove_dates", to: "connections#remove_dates", as: "connection_remove_dates"
    patch "/connections/:id/notify",      to: "connections#notify",      as: "connection_notify"
    post  "/connections/:id/dates",       to: "connections#answer_date", as: "connection_dates"

    # Messages
    resources :messages, only: [ :index, :show, :create ] do
      member do
        post :reply
        post :mark_unread
        post "react/:emoji", action: :react, as: :react
        post :vote_poll
        post :close_poll
        delete :destroy
      end
      collection do
        post :mark_all_read
        get "production/:production_id", action: :production, as: :production
        get "production/:production_id/:id", action: :show, as: :production_message
        get "production_data/:production_id", action: :production_data, as: :production_data
      end
    end

    # Producer setup — combined first-run flow for brand-new producers with no
    # organization: what are you creating -> name it -> pick a plan. Creates the
    # Organization and Production together; existing-org users use the wizard.
    get    "/setup",              to: "producer_setup#show",              as: "producer_setup"
    get    "/setup/who",          to: "producer_setup#who",               as: "producer_setup_who"
    post   "/setup/who",          to: "producer_setup#save_who"
    get    "/setup/organization", to: "producer_setup#organization",      as: "producer_setup_organization"
    post   "/setup/organization", to: "producer_setup#save_organization"
    post   "/setup/venue",        to: "producer_setup#venue",             as: "producer_setup_venue"
    get    "/setup/first-show",   to: "producer_setup#first_show",        as: "producer_setup_first_show"
    post   "/setup/first-show",   to: "producer_setup#save_first_show"
    get    "/setup/tickets",      to: "producer_setup#tickets",           as: "producer_setup_tickets"
    post   "/setup/tickets",      to: "producer_setup#save_tickets"
    get    "/setup/price",        to: "producer_setup#price",             as: "producer_setup_price"
    get    "/setup/ticket-page",  to: "producer_setup#ticket_page",       as: "producer_setup_ticket_page"
    post   "/setup/put-on-sale",  to: "producer_setup#put_on_sale",       as: "producer_setup_put_on_sale"
    get    "/setup/on-sale",      to: "producer_setup#on_sale",           as: "producer_setup_on_sale"
    delete "/setup/later",        to: "producer_setup#later",             as: "producer_setup_later"
    delete "/setup/reminder",     to: "producer_setup#close_reminder",    as: "producer_setup_reminder"

    # Productions > Wizard
    get    "/productions/new",                to: "production_wizard#name",          as: "productions_wizard"
    post   "/productions/wizard/create",      to: "production_wizard#create_production", as: "productions_wizard_create"
    patch  "/productions/:production_id/next-steps/:step/skip", to: "production_wizard#skip_step", as: "production_skip_step"

    # Shows & Events - org-level (aggregates all productions)
    get  "/shows",              to: "shows#org_index", as: "shows"
    get  "/shows/calendar",     to: "shows#org_calendar", as: "shows_calendar"
    get  "/shows/new",          to: "show_wizard#select_production", as: "shows_new_wizard"
    post "/shows/new",          to: "show_wizard#save_production_selection", as: "shows_save_production_selection"

    # Shows > Wizard (production-level)
    get  "/shows/:production_id/wizard", to: "show_wizard#event_type", as: "shows_wizard"
    post "/shows/:production_id/wizard/event_type", to: "show_wizard#save_event_type", as: "shows_wizard_save_event_type"
    get  "/shows/:production_id/wizard/schedule", to: "show_wizard#schedule", as: "shows_wizard_schedule"
    post "/shows/:production_id/wizard/schedule", to: "show_wizard#save_schedule", as: "shows_wizard_save_schedule"
    get  "/shows/:production_id/wizard/location", to: "show_wizard#location", as: "shows_wizard_location"
    post "/shows/:production_id/wizard/location", to: "show_wizard#save_location", as: "shows_wizard_save_location"
    get  "/shows/:production_id/wizard/details", to: "show_wizard#details", as: "shows_wizard_details"
    post "/shows/:production_id/wizard/details", to: "show_wizard#save_details", as: "shows_wizard_save_details"
    get  "/shows/:production_id/wizard/review", to: "show_wizard#review", as: "shows_wizard_review"
    post "/shows/:production_id/wizard/tickets", to: "show_wizard#save_tickets", as: "shows_wizard_save_tickets"
    post "/shows/:production_id/wizard/create", to: "show_wizard#create_show", as: "shows_wizard_create"
    delete "/shows/:production_id/wizard/cancel", to: "show_wizard#cancel", as: "shows_wizard_cancel"

    # Shows - production-level (new URL pattern: /manage/shows/:production_id)
    get  "/shows/:production_id",          to: "shows#index", as: "production_shows"
    get  "/shows/:production_id/calendar", to: "shows#calendar", as: "production_shows_calendar"
    get  "/shows/:production_id/:id",      to: "shows#show", as: "show"
    get  "/shows/:production_id/:id/edit", to: "shows#edit", as: "edit_show"
    patch "/shows/:production_id/:id",     to: "shows#update", as: "update_show"
    get "/shows/:production_id/:id/confirm_time_change", to: "shows#confirm_time_change", as: "confirm_time_change_show"
    post "/shows/:production_id/:id/apply_time_change", to: "shows#apply_time_change", as: "apply_time_change_show"
    delete "/shows/:production_id/:id",    to: "shows#destroy"
    get "/shows/:production_id/:id/cancel", to: "shows#cancel", as: "cancel_show_form"
    patch "/shows/:production_id/:id/cancel_show", to: "shows#cancel_show", as: "cancel_show"
    delete "/shows/:production_id/:id/delete_show", to: "shows#delete_show", as: "delete_show"
    patch "/shows/:production_id/:id/uncancel", to: "shows#uncancel", as: "uncancel_show"
    # Cancel or move this date (Tim, 2026-11-27): one flow for canceling,
    # moving, deleting, and bringing back dates (DateChangesController).
    get    "/shows/:production_id/:show_id/change",      to: "date_changes#new",           as: "new_date_change"
    post   "/shows/:production_id/:show_id/change",      to: "date_changes#create",        as: "create_date_change"
    get    "/shows/:production_id/:show_id/bring-back",  to: "date_changes#new_restore",   as: "new_date_restore"
    delete "/shows/:production_id/:show_id/delete-date", to: "date_changes#destroy_dates", as: "delete_dates"
    get    "/contracts/:contract_id/dates/:show_id/move", to: "date_changes#new_contract_move", as: "move_contract_date"
    get    "/changes/:id",                to: "date_changes#show",          as: "date_change"
    get    "/changes/:id/progress",       to: "date_changes#progress",      as: "date_change_progress"
    get    "/changes/:id/dates",          to: "date_changes#dates",         as: "date_change_dates"
    patch  "/changes/:id/dates",          to: "date_changes#save_dates"
    get    "/changes/:id/when",           to: "date_changes#when_page",     as: "date_change_when"
    patch  "/changes/:id/when",           to: "date_changes#save_when"
    get    "/changes/:id/check",          to: "date_changes#check",         as: "date_change_check"
    get    "/changes/:id/touches",        to: "date_changes#touches",       as: "date_change_touches"
    patch  "/changes/:id/touches",        to: "date_changes#save_touches"
    get    "/changes/:id/review",         to: "date_changes#review",        as: "date_change_review"
    post   "/changes/:id/apply",          to: "date_changes#apply",         as: "apply_date_change"
    get    "/changes/:id/restore",        to: "date_changes#restore",       as: "date_change_restore"
    post   "/changes/:id/restore",        to: "date_changes#apply_restore", as: "apply_date_change_restore"
    post   "/changes/:id/problems/:key/retry",   to: "date_changes#retry_problem",   as: "retry_date_change_problem"
    post   "/changes/:id/problems/:key/resolve", to: "date_changes#resolve_problem", as: "resolve_date_change_problem"
    # A show's own items from the organization's list of visual assets
    # (ShowAssets), each held to its specification.
    post   "/shows/:production_id/:id/assets/:spec_id",        to: "show_assets#upload",         as: "show_asset", constraints: { id: /\d+/, spec_id: /\d+/ }
    patch  "/shows/:production_id/:id/assets/:spec_id",        to: "show_assets#save_text",      constraints: { id: /\d+/, spec_id: /\d+/ }
    delete "/shows/:production_id/:id/assets/:spec_id",        to: "show_assets#remove",         constraints: { id: /\d+/, spec_id: /\d+/ }
    post   "/shows/:production_id/:id/assets/:spec_id/series", to: "show_assets#copy_to_series", as: "show_asset_series", constraints: { id: /\d+/, spec_id: /\d+/ }
    post "/shows/:production_id/:id/link_show", to: "shows#link_show", as: "link_show"
    delete "/shows/:production_id/:id/unlink_show", to: "shows#unlink_show", as: "unlink_show"
    delete "/shows/:production_id/:id/delete_linkage", to: "shows#delete_linkage", as: "delete_linkage_show"
    patch "/shows/:production_id/:id/add_to_series", to: "shows#add_to_series", as: "add_to_series_show"
    post "/shows/:production_id/:id/link_into_series", to: "shows#link_into_series", as: "link_into_series_show"
    post "/shows/:production_id/:id/turn_casting_on", to: "shows#turn_casting_on", as: "turn_casting_on_show"
    get  "/shows/:production_id/:id/attendance", to: "shows#attendance", as: "attendance_show"
    patch "/shows/:production_id/:id/update_attendance", to: "shows#update_attendance", as: "update_attendance_show"
    post "/shows/:production_id/:id/create_walkin", to: "shows#create_walkin", as: "create_walkin_show"
    patch "/shows/:production_id/:id/transfer", to: "shows#transfer", as: "transfer_show"
    get  "/shows/:production_id/:id/transfer", to: "shows#transfer_select", as: "transfer_show_select"
    get  "/shows/:production_id/:id/transfer/preview", to: "shows#transfer_preview", as: "transfer_show_preview"

    # Visual Assets (production-level)
    delete "/shows/:production_id/visual_assets/:id/destroy_poster", to: "visual_assets#destroy_poster", as: "destroy_poster_production_visual_asset"
    patch "/shows/:production_id/visual_assets/:id/set_primary_poster", to: "visual_assets#set_primary_poster", as: "set_primary_poster_production_visual_asset"
    delete "/shows/:production_id/visual_assets/wide_image", to: "visual_assets#remove_wide_image", as: "wide_image_production_visual_asset"
    # The organization's list on a production (Tim, 2026-11-19): one upload
    # for any item, its written items, its own additional files, and the one
    # link that asks someone outside for them.
    get    "/shows/:production_id/visual_assets/originals",       to: "visual_assets#download_originals", as: "originals_production_visual_asset"
    post   "/shows/:production_id/visual_assets/upload",          to: "visual_assets#upload",           as: "upload_production_visual_asset"
    patch  "/shows/:production_id/visual_assets/text/:spec_id",   to: "visual_assets#save_text",        as: "text_production_visual_asset"
    delete "/shows/:production_id/visual_assets/item/:spec_id",   to: "visual_assets#remove_item",      as: "item_production_visual_asset"
    post   "/shows/:production_id/visual_assets/files",           to: "visual_assets#add_file",         as: "files_production_visual_asset"
    delete "/shows/:production_id/visual_assets/files/:id",       to: "visual_assets#remove_file",      as: "file_production_visual_asset"
    post   "/shows/:production_id/visual_assets/request",         to: "visual_assets#send_request",     as: "request_production_visual_asset"
    post   "/shows/:production_id/visual_assets/request/remind",  to: "visual_assets#remind_request",   as: "remind_production_visual_asset"
    post   "/shows/:production_id/visual_assets/request/off",     to: "visual_assets#turn_off_request", as: "turn_off_production_visual_asset"
    post   "/shows/:production_id/visual_assets/request/new_link", to: "visual_assets#new_link",        as: "new_link_production_visual_asset"

    # Sign-ups - org-level (aggregates all productions)
    get  "/signups",            to: "signups#org_index", as: "signups"
    get  "/signups/forms",      to: "sign_up_forms#org_index", as: "signups_all_forms"

    # Sign-ups - org-level wizards (production selection first)

    # A new sign-up (1.5.3): one window, the production chosen in it. Its
    # page is the window open; any page can open the window itself
    # (manage/sign_up_forms/new_window).
    get  "/signups/forms/new", to: "sign_up_forms#new", as: "new_sign_up"
    post "/signups/forms",     to: "sign_up_forms#create", as: "create_sign_up"
    # The old name of the same page, until the Sign-ups home's rewrite stops calling it.

    # Sign-ups - production-level (new URL pattern: /manage/signups/:production_id)
    get  "/signups/:production_id", to: "signups#index", as: "signups_production"

    # Sign-ups > Forms - production-level (new URL pattern: /manage/signups/forms/:production_id)
    get  "/signups/forms/:production_id", to: "sign_up_forms#index", as: "signups_forms"
    get  "/signups/forms/:production_id/archived", to: "sign_up_forms#archived", as: "signups_forms_archived"

    get  "/signups/forms/:production_id/:id", to: "sign_up_forms#show", as: "signups_form"
    delete "/signups/forms/:production_id/:id", to: "sign_up_forms#destroy", as: "destroy_signups_form"
    # Settings: one page on the settings frame, a section at a time.
    get   "/signups/forms/:production_id/:id/settings", to: "sign_up_form_settings#show", as: "settings_signups_form"
    get   "/signups/forms/:production_id/:id/settings/:section", to: "sign_up_form_settings#show", as: "settings_section_signups_form"
    patch "/signups/forms/:production_id/:id/settings/:section", to: "sign_up_form_settings#update", as: "update_settings_signups_form"
    get  "/signups/forms/:production_id/:id/preview", to: "sign_up_forms#preview", as: "preview_signups_form"
    get  "/signups/forms/:production_id/:id/print_list", to: "sign_up_forms#print_list", as: "print_list_signups_form"
    patch "/signups/forms/:production_id/:id/toggle_active", to: "sign_up_forms#toggle_active", as: "toggle_active_signups_form"
    patch "/signups/forms/:production_id/:id/archive", to: "sign_up_forms#archive", as: "archive_signups_form"
    patch "/signups/forms/:production_id/:id/unarchive", to: "sign_up_forms#unarchive", as: "unarchive_signups_form"
    patch "/signups/forms/:production_id/:id/transfer", to: "sign_up_forms#transfer", as: "transfer_signups_form"
    post "/signups/forms/:production_id/:id/create_question", to: "sign_up_forms#create_question", as: "create_question_signups_form"
    patch "/signups/forms/:production_id/:id/update_question/:question_id", to: "sign_up_forms#update_question", as: "update_question_signups_form"
    delete "/signups/forms/:production_id/:id/destroy_question/:question_id", to: "sign_up_forms#destroy_question", as: "destroy_question_signups_form"
    post "/signups/forms/:production_id/:id/reorder_questions", to: "sign_up_forms#reorder_questions", as: "reorder_questions_signups_form"
    post "/signups/forms/:production_id/:id/register", to: "sign_up_forms#register", as: "register_signups_form"
    delete "/signups/forms/:production_id/:id/cancel_registration/:registration_id", to: "sign_up_forms#cancel_registration", as: "cancel_registration_signups_form"
    patch "/signups/forms/:production_id/:id/move_registration/:registration_id", to: "sign_up_forms#move_registration", as: "move_registration_signups_form"
    # A person's dot menu on the sign-up's page: What they do, talent pools,
    # and casting, each a window loaded when it opens.
    get   "/signups/forms/:production_id/:id/people/:registration_id/does",  to: "sign_up_people#does",       as: "does_signups_person"
    patch "/signups/forms/:production_id/:id/people/:registration_id/does",  to: "sign_up_people#update_does"
    get   "/signups/forms/:production_id/:id/people/:registration_id/pools", to: "sign_up_people#pools",      as: "pools_signups_person"
    patch "/signups/forms/:production_id/:id/people/:registration_id/pools", to: "sign_up_people#update_pools"
    get   "/signups/forms/:production_id/:id/people/:registration_id/cast",  to: "sign_up_people#cast",       as: "cast_signups_person"
    post  "/signups/forms/:production_id/:id/people/:registration_id/cast",  to: "sign_up_people#create_cast"

    # An audition's own pages (1.5.3, Tim 2026-12-19): one page with its
    # sections down the left (People, Sessions, Form, Settings). Its address
    # names no production, since an audition can be the organization's.
    get    "/auditions/new",                                  to: "auditions#new",                 as: "new_audition"
    post   "/auditions",                                      to: "auditions#create",              as: "auditions"
    get    "/auditions/:id",                                  to: "auditions#show",                as: "audition", constraints: { id: /\d+/ }
    delete "/auditions/:id",                                  to: "auditions#destroy"
    patch  "/auditions/:id/open",                             to: "auditions#reopen",              as: "reopen_audition"
    patch  "/auditions/:id/pause",                            to: "auditions#pause",               as: "pause_audition"
    patch  "/auditions/:id/close",                            to: "auditions#close",               as: "close_audition"
    get    "/auditions/:id/people/:person_id",                to: "audition_people#show",          as: "audition_person"
    post   "/auditions/:id/people/:person_id/vote",           to: "audition_people#vote",          as: "audition_person_vote"
    get    "/auditions/:id/people/:person_id/decide",         to: "audition_people#decide",        as: "audition_person_decide"
    patch  "/auditions/:id/people/:person_id/decide",         to: "audition_people#save_decision"
    delete "/auditions/:id/people/:person_id/decide",         to: "audition_people#undo_decision"
    patch  "/auditions/:id/people/:person_id/remove",         to: "audition_people#remove",        as: "audition_person_remove"
    patch  "/auditions/:id/people/:person_id/restore",        to: "audition_people#restore",       as: "audition_person_restore"
    get    "/auditions/:id/decide",                           to: "audition_people#decide_several", as: "audition_decide_several"
    patch  "/auditions/:id/decide",                           to: "audition_people#save_several"
    get    "/auditions/:id/sessions",                         to: "audition_sessions#index",       as: "audition_sessions"
    get    "/auditions/:id/sessions/everyone",                to: "audition_sessions#everyone",    as: "audition_sessions_everyone"
    post   "/auditions/:id/sessions",                         to: "audition_sessions#create"
    patch  "/auditions/:id/sessions/:session_id",             to: "audition_sessions#update",      as: "audition_session"
    delete "/auditions/:id/sessions/:session_id",             to: "audition_sessions#destroy"
    post   "/auditions/:id/sessions/:session_id/people",      to: "audition_sessions#place",       as: "audition_session_people"
    delete "/auditions/:id/sessions/:session_id/people/:person_id", to: "audition_sessions#unplace", as: "audition_session_person"
    patch  "/auditions/:id/sessions/:session_id/people/:person_id", to: "audition_sessions#move"
    get    "/auditions/:id/form",                             to: "audition_forms#show",           as: "audition_form"
    patch  "/auditions/:id/form",                             to: "audition_forms#update"
    post   "/auditions/:id/form/questions",                   to: "audition_forms#create_question", as: "audition_form_questions"
    patch  "/auditions/:id/form/questions/:question_id",      to: "audition_forms#update_question", as: "audition_form_question"
    delete "/auditions/:id/form/questions/:question_id",      to: "audition_forms#destroy_question"
    post   "/auditions/:id/form/questions/order",             to: "audition_forms#reorder_questions", as: "audition_form_question_order"
    get    "/auditions/:id/form/preview",                     to: "audition_forms#preview",        as: "audition_form_preview"
    get    "/auditions/:id/settings(/:section)",              to: "audition_settings#show",        as: "audition_settings"
    patch  "/auditions/:id/settings/:section",                to: "audition_settings#update",      as: "update_audition_settings"
    get    "/auditions/:id/notify",                           to: "audition_notify#show",          as: "audition_notify"
    post   "/auditions/:id/notify",                           to: "audition_notify#create"

    # Addresses from before 1.5.3, in emails and bookmarks: to the audition's
    # page, or the person on it.
    get "/signups/auditions/:production_id(/*rest)", to: "audition_old_addresses#show", as: "old_audition_address", format: false

    # Casting - org-level (aggregates all productions)
    get "/casting",            to: "casting#org_index", as: "casting"
    # Lineups: the running orders and lists of roles an organization keeps
    # to use again. /casting/roles was a list of productions (to 2026-12-18).
    get    "/casting/lineups",     to: "lineups#index",   as: "casting_lineups"
    delete "/casting/lineups/:id", to: "lineups#destroy", as: "casting_lineup"
    get    "/casting/roles",       to: redirect("/manage/casting/lineups")
    # Talent pools, every one in one list; "match" counts who a new pool would hold.
    get    "/casting/talent-pools",                  to: "talent_pools#index",         as: "casting_talent_pools"
    post   "/casting/talent-pools",                  to: "talent_pools#create"
    get    "/casting/talent-pools/match",            to: "talent_pools#match",         as: "casting_pool_match"
    get    "/casting/talent-pools/:id",              to: "talent_pools#show",          as: "casting_pool"
    patch  "/casting/talent-pools/:id",              to: "talent_pools#update"
    delete "/casting/talent-pools/:id",              to: "talent_pools#destroy"
    post   "/casting/talent-pools/:id/people",       to: "talent_pools#add_people",    as: "casting_pool_people"
    post   "/casting/talent-pools/:id/remove",       to: "talent_pools#remove_people", as: "casting_pool_remove"
    post   "/casting/talent-pools/:id/copy",         to: "talent_pools#copy_people",   as: "casting_pool_copy"
    post   "/casting/talent-pools/:id/put-back",     to: "talent_pools#put_back",      as: "casting_pool_put_back"
    delete "/casting/talent-pools/:id/invitations/:invitation_id", to: "talent_pools#take_back_invitation", as: "casting_pool_invitation"
    # What they do, and Good for
    get    "/casting/lists",                         to: "casting_labels#edit",          as: "casting_labels"
    patch  "/casting/lists",                         to: "casting_labels#update"
    post   "/casting/lists/people",                  to: "casting_labels#add_to_people", as: "casting_labels_people"
    get    "/casting/lists/people/:person_id",       to: "casting_labels#person",        as: "casting_labels_person"
    patch  "/casting/lists/people/:person_id",       to: "casting_labels#update_person"

    # Casting Tables (org-level)
    get  "/casting/tables",              to: "casting_tables#index", as: "casting_tables"
    post "/casting/tables",              to: "casting_tables#create", as: "create_casting_table"
    get  "/casting/tables/options",      to: "casting_tables#options", as: "casting_table_options"
    get "/casting/tables/:id",           to: "casting_tables#show", as: "casting_table"
    delete "/casting/tables/:id",          to: "casting_tables#destroy"
    patch "/casting/tables/:id",           to: "casting_tables#update", as: "update_casting_table"
    patch "/casting/tables/:id/contents",  to: "casting_tables#contents", as: "casting_table_contents"
    get   "/casting/tables/:id/spot",      to: "casting_tables#spot", as: "casting_table_spot"
    get   "/casting/tables/:id/cell",      to: "casting_tables#cell", as: "casting_table_cell"
    post  "/casting/tables/:id/assign",    to: "casting_tables#assign", as: "casting_table_assign"
    delete "/casting/tables/:id/unassign", to: "casting_tables#unassign", as: "casting_table_unassign"
    get   "/casting/tables/:id/summary",   to: "casting_tables#summary", as: "casting_table_summary"
    post  "/casting/tables/:id/finalize",  to: "casting_tables#finalize", as: "casting_table_finalize"
    post  "/casting/tables/:id/resend_notifications", to: "casting_tables#resend_notifications", as: "casting_table_resend_notifications"

    # Casting Table - Edit Members (separate tab)
    post "/casting/tables/:id/add_member",   to: "casting_tables#add_member", as: "casting_table_add_member"

    # Organization-wide Availability (must be before :production_id routes)
    get  "/casting/availability", to: "casting_availability#org_index", as: "org_availability"
    get  "/casting/availability/person_modal/:id", to: "casting_availability#org_person_modal", as: "org_availability_person_modal"
    get  "/casting/availability/show_modal/:id", to: "casting_availability#org_show_modal", as: "org_availability_show_modal"
    post "/casting/availability/cast_person", to: "casting_availability#org_cast_person", as: "org_availability_cast_person"
    post "/casting/availability/sign_up_person", to: "casting_availability#org_sign_up_person", as: "org_availability_sign_up_person"
    post "/casting/availability/register_person", to: "casting_availability#org_register_person", as: "org_availability_register_person"
    post "/casting/availability/pre_register", to: "casting_availability#org_pre_register", as: "org_availability_pre_register"
    post "/casting/availability/pre_register_all", to: "casting_availability#org_pre_register_all", as: "org_availability_pre_register_all"
    post "/casting/availability/set_availability", to: "casting_availability#org_set_availability", as: "org_availability_set_availability"

    # Questionnaires (under contacts section)
    get  "/contacts/questionnaires",          to: "questionnaires#index",    as: "contacts_questionnaires"
    get  "/contacts/questionnaires/new",      to: "questionnaires#new",      as: "new_contacts_questionnaire"
    post "/contacts/questionnaires",          to: "questionnaires#create",   as: "create_contacts_questionnaire"
    get  "/contacts/questionnaires/:id",      to: "questionnaires#show",     as: "contacts_questionnaire"
    patch "/contacts/questionnaires/:id",     to: "questionnaires#update",   as: "update_contacts_questionnaire"
    get  "/contacts/questionnaires/:id/form", to: "questionnaires#form",     as: "form_contacts_questionnaire"
    get  "/contacts/questionnaires/:id/preview", to: "questionnaires#preview", as: "preview_contacts_questionnaire"
    post "/contacts/questionnaires/:id/create_question", to: "questionnaires#create_question", as: "create_question_contacts_questionnaire"
    patch "/contacts/questionnaires/:id/update_question/:question_id", to: "questionnaires#update_question", as: "update_question_contacts_questionnaire"
    delete "/contacts/questionnaires/:id/destroy_question/:question_id", to: "questionnaires#destroy_question", as: "destroy_question_contacts_questionnaire"
    post "/contacts/questionnaires/:id/reorder_questions", to: "questionnaires#reorder_questions", as: "reorder_questions_contacts_questionnaire"
    post "/contacts/questionnaires/:id/invite_people", to: "questionnaires#invite_people", as: "invite_people_contacts_questionnaire"
    patch "/contacts/questionnaires/:id/archive", to: "questionnaires#archive", as: "archive_contacts_questionnaire"
    patch "/contacts/questionnaires/:id/unarchive", to: "questionnaires#unarchive", as: "unarchive_contacts_questionnaire"
    get  "/contacts/questionnaires/:id/responses", to: "questionnaires#responses", as: "responses_contacts_questionnaire"
    get  "/contacts/questionnaires/:id/responses/table", to: "questionnaires#responses_table", as: "responses_table_contacts_questionnaire"
    get  "/contacts/questionnaires/:id/responses/:response_id", to: "questionnaires#show_response", as: "response_contacts_questionnaire"

    # Casting - production-level (new URL pattern: /manage/casting/:production_id)
    patch "/casting/staffing-offers/:id", to: "staffing_offers#update", as: "staffing_offer"
    patch "/casting/:production_id/run/roles/:role_id", to: "run_casts#update", as: "casting_run_role"
    post  "/casting/:production_id/run/roles/:role_id/step-in", to: "run_casts#step_in", as: "casting_run_step_in"
    post  "/casting/:production_id/run/roles/:role_id/step-out", to: "run_casts#step_out", as: "casting_run_step_out"
    post  "/casting/:production_id/run/notify", to: "run_casts#notify", as: "casting_run_notify"
    get  "/casting/:production_id", to: "casting#index", as: "casting_production"
    get  "/casting/:production_id/settings", to: "casting_settings#show", as: "casting_settings"
    patch "/casting/:production_id/settings", to: "casting_settings#update", as: "update_casting_settings"
    get  "/casting/:production_id/settings/:section", to: "casting_settings#show", as: "casting_settings_section"
    # The shared People Picker's search (V1.1 plan §5), for every picker sheet.
    get  "/people-picker/search", to: "people_picker#search", as: "people_picker_search"
    # The person selector (shared/person_select): one source's people, A to Z.
    get  "/people-picker/choose", to: "people_picker#choose", as: "people_picker_choose"

    # "We cast people in this production" / "We don't": the production's answer,
    # and which of its coming dates are cast.
    patch "/casting/:production_id/settings/answer", to: "casting_settings#update_answer", as: "casting_answer"
    patch "/casting/:production_id/settings/dates", to: "casting_settings#update_dates", as: "casting_dates"

    # Casting > Set up casting, step by step (the first time; later changes
    # happen in Casting Settings)
    get    "/casting/:production_id/setup",        to: "casting_setup#how",        as: "casting_setup"
    post   "/casting/:production_id/setup",        to: "casting_setup#save_how",   as: "casting_setup_save"

    # Casting > Availability (new URL pattern: /manage/casting/:production_id/availability)
    get  "/casting/:production_id/availability", to: "casting_availability#index", as: "casting_availability"
    post "/casting/:production_id/availability/request", to: "casting_availability#request_availability", as: "casting_availability_request"
    post "/casting/:production_id/availability/requests/:id/remind", to: "casting_availability#remind", as: "casting_availability_remind"
    get  "/casting/:production_id/availability/:id/show_modal", to: "casting_availability#show_modal", as: "show_modal_casting_availability"

    # Casting > Roles
    get "/casting/:production_id/roles", to: "roles#index", as: "casting_order"
    get "/casting/:production_id/roles/new", to: "roles#new", as: "new_casting_role"
    get "/casting/:production_id/roles/:id/edit", to: "roles#edit", as: "edit_casting_role"
    post "/casting/:production_id/roles", to: "roles#create", as: "create_casting_role"
    patch "/casting/:production_id/roles/:id", to: "roles#update", as: "update_casting_role"
    delete "/casting/:production_id/roles/:id", to: "roles#destroy", as: "destroy_casting_role"
    post "/casting/:production_id/roles/reorder", to: "roles#reorder", as: "reorder_casting_roles"
    post   "/casting/:production_id/roles/show", to: "roles#add_show", as: "casting_order_add_show"
    post   "/casting/:production_id/roles/segments", to: "roles#add_segment", as: "casting_order_segments"
    patch  "/casting/:production_id/roles/segments/:segment_id", to: "roles#update_segment", as: "casting_order_segment"
    delete "/casting/:production_id/roles/segments/:segment_id", to: "roles#remove_segment"
    post "/casting/:production_id/saved_lineups", to: "saved_lineups#create", as: "casting_saved_lineups"
    post "/casting/:production_id/saved_lineups/:id/use", to: "saved_lineups#use", as: "use_casting_saved_lineup"
    delete "/casting/:production_id/saved_lineups/:id", to: "saved_lineups#destroy", as: "casting_saved_lineup"

    # Casting > Talent Pools
    # Who a production casts from (the address is in emails sent before 1.5.2)
    get    "/casting/:production_id/talent-pools",          to: "cast_from#show",            as: "casting_talent_pool"
    patch  "/casting/:production_id/talent-pools/use",      to: "cast_from#use_pool",        as: "casting_talent_pool_use"
    patch  "/casting/:production_id/talent-pools/good-for", to: "cast_from#update_good_for", as: "casting_talent_pool_good_for"
    post   "/casting/:production_id/talent-pools/put-back", to: "cast_from#put_back",        as: "casting_talent_pool_put_back"

    # Casting > Shows (new URL pattern: /manage/casting/:production_id/:show_id)
    get "/casting/:production_id/:show_id/cast", to: "casting#show_cast", as: "casting_show_cast"
    get "/casting/:production_id/:show_id/board", to: "casting#board", as: "casting_show_board"
    # One date's casting settings: what it does its own way
    get   "/casting/:production_id/:show_id/settings", to: "date_casting_settings#show", as: "casting_show_settings"
    patch "/casting/:production_id/:show_id/settings", to: "date_casting_settings#update"
    post "/casting/:production_id/:show_id/assign_person_to_role", to: "casting#assign_person_to_role", as: "casting_show_assign_person"
    post "/casting/:production_id/:show_id/assign_guest_to_role", to: "casting#assign_guest_to_role", as: "casting_show_assign_guest"
    post "/casting/:production_id/:show_id/remove_person_from_role", to: "casting#remove_person_from_role", as: "casting_show_remove_person"
    post "/casting/:production_id/:show_id/replace_assignment", to: "casting#replace_assignment", as: "casting_show_replace_assignment"
    post "/casting/:production_id/:show_id/move_assignment", to: "casting#move_assignment", as: "casting_show_move_assignment"
    post "/casting/:production_id/:show_id/create_vacancy", to: "casting#create_vacancy", as: "casting_show_create_vacancy"
    post "/casting/:production_id/:show_id/notify", to: "casting#notify_cast", as: "casting_show_notify"
    patch "/casting/:production_id/:show_id/reopen", to: "casting#reopen_casting", as: "casting_show_reopen"
    post "/casting/:production_id/:show_id/call_time", to: "casting#set_call_time", as: "casting_show_call_time"
    get  "/casting/:production_id/:show_id/show_choices", to: "casting#show_choices", as: "casting_show_show_choices"
    post "/casting/:production_id/:show_id/copy_cast_to_linked", to: "casting#copy_cast_to_linked", as: "casting_show_copy_to_linked"

    # Casting > Choosing someone for one spot
    get   "/casting/:production_id/:show_id/choose", to: "casting_choices#index", as: "casting_show_choose"
    get   "/casting/:production_id/:show_id/people/:person_id", to: "casting_choices#person", as: "casting_show_person"
    patch "/casting/:production_id/:show_id/people/:person_id/note", to: "casting_choices#note", as: "casting_show_person_note"

    # Casting > One date's own running order, or its own roles
    get    "/casting/:production_id/:show_id/order", to: "date_orders#index", as: "casting_show_order"
    get    "/casting/:production_id/:show_id/order/new", to: "date_orders#new", as: "new_casting_show_role"
    post   "/casting/:production_id/:show_id/order/reorder", to: "date_orders#reorder", as: "reorder_casting_show_roles"
    post   "/casting/:production_id/:show_id/order/reset", to: "date_orders#reset", as: "reset_casting_show_order"
    post   "/casting/:production_id/:show_id/order/show", to: "date_orders#add_show", as: "casting_show_order_add_show"
    patch  "/casting/:production_id/:show_id/order/times", to: "date_orders#times", as: "casting_show_order_times"
    post   "/casting/:production_id/:show_id/order/segments", to: "date_orders#add_segment", as: "casting_show_order_segments"
    patch  "/casting/:production_id/:show_id/order/segments/:segment_id", to: "date_orders#update_segment", as: "casting_show_order_segment"
    delete "/casting/:production_id/:show_id/order/segments/:segment_id", to: "date_orders#remove_segment"
    post   "/casting/:production_id/:show_id/order", to: "date_orders#create", as: "create_casting_show_role"
    get    "/casting/:production_id/:show_id/order/:id/edit", to: "date_orders#edit", as: "edit_casting_show_role"
    patch  "/casting/:production_id/:show_id/order/:id", to: "date_orders#update", as: "update_casting_show_role"
    delete "/casting/:production_id/:show_id/order/:id", to: "date_orders#destroy", as: "destroy_casting_show_role"

    # Casting > Vacancies
    get  "/casting/:production_id/vacancies/:id", to: "vacancies#show", as: "casting_vacancy"
    get  "/casting/:production_id/vacancies/:id/people", to: "vacancies#people", as: "people_casting_vacancy"
    post "/casting/:production_id/vacancies/:id/send_invitations", to: "vacancies#send_invitations", as: "send_invitations_casting_vacancy"
    post "/casting/:production_id/vacancies/:id/cancel", to: "vacancies#cancel", as: "cancel_casting_vacancy"
    post "/casting/:production_id/vacancies/:id/reclaim", to: "vacancies#reclaim", as: "reclaim_casting_vacancy"
    post "/casting/:production_id/vacancies/:id/invitations/:invitation_id/resend", to: "vacancy_invitations#resend", as: "resend_casting_vacancy_invitation"

    # Email Groups (used for casting email notifications)

    # Audition Email Assignments

    # Contacts - the people listing
    get "/contacts",          to: "directory#index", as: "contacts"

    # Contacts - people (new URL pattern: /manage/contacts/people/:id)
    get "/contacts/people/:id", to: "people#show", as: "contacts_person"
    patch "/contacts/people/:id", to: "people#update", as: "update_contacts_person"

    resources :organizations, except: %i[edit create] do
      member do
        get :confirm_delete
        post :transfer_ownership
        # Changing the time zone: what moves, and keep the clock or the moment.
        get :time_zone
        post :time_zone, action: :change_time_zone
        delete :remove_logo
        # Named settings sections, so a link never depends on tab position.
        get "section/:section", action: :show, as: :section
        # Organization settings → Nonprofit: the answer, its certificate, and
        # taking a paper off file (NonprofitStatus).
        patch "nonprofit", action: :update_nonprofit, as: :nonprofit
        patch "nonprofit/certificate", action: :update_certificate, as: :nonprofit_certificate
        delete "nonprofit/papers/:paper", action: :remove_paper, as: :nonprofit_paper, constraints: { paper: /irs_letter|certificate/ }
      end
    end

    # Organization settings → Integrations → Square (Books V1.3, plan §9.3).
    get    "organizations/:id/integrations/square",         to: "integrations#square",     as: "organization_square"
    post   "organizations/:id/integrations/square/connect", to: "integrations#connect",    as: "connect_organization_square"
    patch  "organizations/:id/integrations/square",         to: "integrations#update"
    post   "organizations/:id/integrations/square/pull",    to: "integrations#pull",       as: "pull_organization_square"
    delete "organizations/:id/integrations/square",         to: "integrations#disconnect"
    get    "integrations/square/callback",                  to: "integrations#callback",   as: "square_callback"
    get    "organizations/:id/integrations/google_calendar",         to: "google_calendar#show",       as: "organization_google_calendar"
    post   "organizations/:id/integrations/google_calendar/connect", to: "google_calendar#connect",    as: "connect_organization_google_calendar"
    patch  "organizations/:id/integrations/google_calendar",         to: "google_calendar#update"
    post   "organizations/:id/integrations/google_calendar/sync",    to: "google_calendar#sync",       as: "sync_organization_google_calendar"
    # Organization settings → Integrations → Connected tools and the API.
    post   "organizations/:id/integrations/keys",              to: "api_keys#create",  as: "organization_api_keys"
    get    "organizations/:id/integrations/keys/:key_id",      to: "api_keys#show",    as: "organization_api_key"
    delete "organizations/:id/integrations/keys/:key_id",      to: "api_keys#destroy"
    get    "organizations/:id/integrations/webhooks",          to: "webhook_endpoints#index",  as: "organization_webhooks"
    post   "organizations/:id/integrations/webhooks",          to: "webhook_endpoints#create"
    patch  "organizations/:id/integrations/webhooks/:endpoint_id", to: "webhook_endpoints#update", as: "organization_webhook"
    delete "organizations/:id/integrations/webhooks/:endpoint_id", to: "webhook_endpoints#destroy"
    post   "organizations/:id/integrations/webhooks/:endpoint_id/test", to: "webhook_endpoints#test", as: "test_organization_webhook"
    delete "organizations/:id/integrations/google_calendar",         to: "google_calendar#disconnect"
    # Website forms (Tim, 2026-12-07): forms on the organization's own website.
    get    "organizations/:id/integrations/forms",                      to: "website_forms#index",   as: "organization_website_forms"
    post   "organizations/:id/integrations/forms",                      to: "website_forms#create"
    get    "organizations/:id/integrations/forms/:form_id",             to: "website_forms#show",    as: "organization_website_form"
    patch  "organizations/:id/integrations/forms/:form_id",             to: "website_forms#update"
    delete "organizations/:id/integrations/forms/:form_id",             to: "website_forms#destroy"
    patch  "organizations/:id/integrations/forms/:form_id/submissions/:submission_id", to: "website_forms#handle", as: "organization_website_form_submission"
    delete "organizations/:id/integrations/forms/:form_id/submissions/:submission_id", to: "website_forms#destroy_submission"
    get    "integrations/google_calendar/callback",                  to: "google_calendar#callback",   as: "google_calendar_callback"

    # The organization's services (Organization settings → Services; Pro).
    post   "services",     to: "house_services#create",  as: "house_services"
    patch  "services/:id", to: "house_services#update",  as: "house_service"
    delete "services/:id", to: "house_services#destroy"

    # The organization's visual asset specifications (Organization settings → Visual Assets).
    post   "visual-assets/specs",         to: "asset_specs#create",  as: "asset_specs"
    post   "visual-assets/specs/reorder", to: "asset_specs#reorder", as: "reorder_asset_specs"
    patch  "visual-assets/specs/:id",     to: "asset_specs#update",  as: "asset_spec"
    delete "visual-assets/specs/:id",     to: "asset_specs#destroy"

    # Reports (Pro tier)
    scope path: "reports" do
      get "/",                     to: "reports#index",                 as: "reports"
      get "/revenue-by-production", to: "reports#revenue_by_production", as: "report_revenue_by_production"
      get "/revenue-over-time",     to: "reports#revenue_over_time",     as: "report_revenue_over_time"
      get "/events-summary",        to: "reports#events_summary",        as: "report_events_summary"
      get "/cast-participation",    to: "reports#cast_participation",    as: "report_cast_participation"
      get "/payouts-summary",       to: "reports#payouts_summary",       as: "report_payouts_summary"
      get "/ticket-sales-by-show",  to: "reports#ticket_sales_by_show",  as: "report_ticket_sales_by_show"
      get "/ticket-sales-by-date",  to: "reports#ticket_sales_by_date",  as: "report_ticket_sales_by_date"
      get "/ticket-sales-by-type",  to: "reports#ticket_sales_by_type",  as: "report_ticket_sales_by_type"
      get "/ticket-sales-by-channel", to: "reports#ticket_sales_by_channel", as: "report_ticket_sales_by_channel"
      get "/ticket-buyers",         to: "reports#ticket_buyers",         as: "report_ticket_buyers"
      get "/donations",             to: "reports#donations",             as: "report_donations"
      get "/gift-certificates",     to: "reports#gift_certificates",     as: "report_gift_certificates"
      get "/contract-money-by-date",     to: "reports#contract_money_by_date",     as: "report_contract_money_by_date"
      get "/contract-money-by-contract", to: "reports#contract_money_by_contract", as: "report_contract_money_by_contract"
      get "/contract-payments",          to: "reports#contract_payments",          as: "report_contract_payments"
      get "/contract-dates-by-room",     to: "reports#contract_dates_by_room",     as: "report_contract_dates_by_room"
    end

    # Subscription billing (Producer / Pro)
    get  "/billing",          to: "billing#show",     as: "billing"
    get  "/billing/upgrade/:feature", to: "billing#upgrade", as: "billing_upgrade"
    post "/billing/checkout", to: "billing#checkout", as: "billing_checkout"
    get  "/billing/success",  to: "billing#success",  as: "billing_success"
    post "/billing/portal",   to: "billing#portal",   as: "billing_portal"
    get  "/billing/portal_return", to: "billing#portal_return", as: "billing_portal_return"
    post "/billing/cancel_pro", to: "billing#cancel_pro", as: "billing_cancel_pro"
    post "/billing/keep_pro", to: "billing#keep_pro", as: "billing_keep_pro"
    get  "/billing/statements/:id", to: "billing#statement", as: "billing_statement"
    get  "/billing/invoices/:id", to: "billing#invoice", as: "billing_invoice"
    patch "/billing/contacts",   to: "billing#update_contacts", as: "billing_contacts"

    # Agreement templates (org-level) - nested under organization for better URL structure
    scope path: "organization" do
      resources :agreement_templates, except: [ :show ] do
        member do
          get :preview
        end
      end
    end

    resources :team, only: [ :index ] do
      collection do
        get :search
        post :invite
        delete :revoke_invite
        delete :remove_member
      end
      member do
        get :permissions
        patch :update_access
      end
    end

    resources :team_invitations, only: [] do
      collection do
        get "accept/:token", to: "team_invitations#accept", as: :accept
        post "accept/:token", to: "team_invitations#do_accept", as: :do_accept
      end
    end

    # Person invitations - for inviting cast members to join a production company
    get  "person_invitations/accept/:token",  to: "person_invitations#accept",    as: "accept_person_invitations"
    post "person_invitations/accept/:token",  to: "person_invitations#do_accept", as: "do_accept_person_invitations"
    post "person_invitations/decline/:token", to: "person_invitations#decline",   as: "decline_person_invitations"

    resources :people, except: %i[destroy edit] do
      collection do
        get :search_for_invite
      end
      member do
        # Used when adding a person to a cast from a person (or person-like) page
        post :remove_from_organization
        patch :update_availability
        get :availability_modal
        get :history
        # The profile card: a person at a glance, opened from their name or headshot.
        get :card
      end
    end

    # Email logs are accessed through contacts (people)
    scope "/contacts" do
    end

    resources :locations, except: %i[new edit] do
      member do
        get :cannot_delete
        patch :archive
        patch :restore
        # The venue it's at is shared by everyone there (Venue): it is
        # changed for another, or CocoScout is asked to correct it.
        post :change_venue
        post :request_correction
      end
    end

    resources :productions, except: [ :new, :create ] do
      member do
        get :confirm_delete
        post :archive
        post :unarchive
        post :check_url_availability
        patch :update_public_key
        # Production team management
        post :add_team_member
        patch :update_team_permission
        delete :remove_team_member
        delete :revoke_production_invite
        # Agreement management
        get :agreement_status
        post :send_agreement_reminders
        # Performer pay (Pay tab): paid or not, and which payout scheme is the default
        patch :update_pay
        patch :update_no_revenue
        # The shared folder on Google Drive, Dropbox, or OneDrive (Documents tab)
        patch :update_documents_link
        # What every show needs (Services tab; Pro)
        patch :update_services
      end

      # Production documents & handbooks (rich text, per-audience sharing).
      # `share` = who can see it (visibility); `productions` = which productions
      # it belongs to (ownership) — two separate concerns.
      resources :documents, except: %i[new] do
        member do
          patch :share
          patch :productions
        end
      end


      resources :shows, except: [ :new, :create ] do
        collection do
          get :recurring_series, to: "shows#recurring_series"
          post :preview_extend_series, to: "shows#preview_extend_series"
          post :extend_series, to: "shows#extend_series"
          post :preview_reschedule, to: "shows#preview_reschedule"
          post :reschedule_future, to: "shows#reschedule_future"
        end
      end

      # Note: Most nested routes have been moved to top-level manage routes
      # Only keeping show-specific nested resources that require production context
    end

    # Staffing section - org-level house staffing. The landing page is now the
    # staff list (people-first hub); the weekly schedule lives under /scheduling.
    get  "staffing",                              to: "staffing#index",                  as: "staffing_index"
    get  "staffing/scheduling",                   to: "staffing#scheduling",             as: "staffing_scheduling"
    get  "staffing/org-chart",                    to: "staffing#org_chart",              as: "staffing_org_chart"
    # Ticketing (Pro; superadmin-only while it's experimental).
    get   "ticketing",                            to: "ticketing#index",                 as: "ticketing"
    get   "ticketing/settings",                   to: "ticketing_settings#show",         as: "ticketing_settings"
    patch "ticketing/settings",                   to: "ticketing_settings#update"
    patch "ticketing/settings/page",              to: "ticketing_settings#update_page",  as: "ticketing_settings_page"
    patch "ticketing/settings/page/colors",       to: "ticketing_settings#update_page_colors", as: "ticketing_settings_page_colors"
    patch "ticketing/settings/tax",               to: "ticketing_settings#update_tax",   as: "ticketing_settings_tax"
    patch "ticketing/settings/refunds",           to: "ticketing_settings#update_refunds", as: "ticketing_settings_refunds"
    patch "ticketing/settings/waitlist",          to: "ticketing_settings#update_waitlist", as: "ticketing_settings_waitlist"
    patch "ticketing/settings/donations",         to: "ticketing_settings#update_donations", as: "ticketing_settings_donations"
    patch "ticketing/settings/pricing",           to: "ticketing_settings#update_pricing", as: "ticketing_settings_pricing"
    patch "ticketing/settings/renewals",          to: "ticketing_settings#update_renewals", as: "ticketing_settings_renewals"
    patch "ticketing/settings/transfers",         to: "ticketing_settings#update_transfers", as: "ticketing_settings_transfers"
    patch "ticketing/settings/notifications",     to: "ticketing_settings#update_notifications", as: "ticketing_settings_notifications"
    patch "ticketing/settings/sharing",           to: "ticketing_settings#update_sharing", as: "ticketing_settings_sharing"
    # Seat charts (advanced ticketing §1), drawn for a room from Rooms and seating.
    get    "ticketing/settings/seat-charts/new",                        to: "seat_charts#new",            as: "new_seat_chart"
    post   "ticketing/settings/seat-charts",                            to: "seat_charts#create",         as: "seat_charts"
    get    "ticketing/settings/seat-charts/:id",                        to: "seat_charts#show",           as: "seat_chart"
    delete "ticketing/settings/seat-charts/:id",                        to: "seat_charts#destroy"
    get    "ticketing/settings/seat-charts/:id/design",                 to: "seat_charts#design",         as: "design_seat_chart"
    put    "ticketing/settings/seat-charts/:id/document",               to: "seat_charts#save_document",  as: "document_seat_chart"
    post   "ticketing/settings/seat-charts/:id/status",                 to: "seat_charts#change_status",  as: "status_seat_chart"
    post   "ticketing/settings/seat-charts/:id/copy",                   to: "seat_charts#copy",           as: "copy_seat_chart"
    # Ticket sets (Ticketing → Settings → Ticket sets): saved ticket types a
    # production or a contract starts from.
    get    "ticketing/settings/ticket-sets/new",      to: "ticket_sets#new",     as: "new_ticket_set"
    post   "ticketing/settings/ticket-sets",          to: "ticket_sets#create",  as: "ticket_sets"
    get    "ticketing/settings/ticket-sets/:id",      to: "ticket_sets#edit",    as: "ticket_set"
    patch  "ticketing/settings/ticket-sets/:id",      to: "ticket_sets#update"
    delete "ticketing/settings/ticket-sets/:id",      to: "ticket_sets#destroy"
    post   "ticketing/settings/ticket-sets/:id/copy", to: "ticket_sets#copy",    as: "copy_ticket_set"
    post   "ticketing/settings/ticket-sets/:id/default", to: "ticket_sets#make_default", as: "default_ticket_set"
    patch "ticketing/settings/comps",             to: "ticketing_settings#update_comps",   as: "ticketing_settings_comps"
    patch "ticketing/settings/gift-certificates", to: "ticketing_settings#update_gift_certificates", as: "ticketing_settings_gift_certificates"
    # Ticketing's side of each room (RoomTicketingSetting): how it sells, its charts, buyer directions.
    patch "ticketing/settings/rooms/:id",         to: "ticketing_settings#update_room",  as: "ticketing_settings_room"
    post  "ticketing/settings/rooms/:id/default-chart", to: "ticketing_settings#default_chart", as: "ticketing_settings_room_default_chart"
    get   "ticketing/settings/:section",          to: "ticketing_settings#show",         as: "ticketing_settings_section"
    post   "ticketing/settings/door",             to: "ticketing_settings#grant_door_access", as: "ticketing_door_access"
    post   "ticketing/settings/door/invite",      to: "ticketing_settings#invite_door_access", as: "ticketing_door_invite"
    patch  "ticketing/settings/door/app",         to: "ticketing_settings#update_door_in_app", as: "ticketing_door_in_app"
    patch  "ticketing/settings/door/tap-to-pay",  to: "ticketing_settings#update_tap_to_pay", as: "ticketing_door_tap_to_pay"
    post   "ticketing/settings/door/:id/resend",  to: "ticketing_settings#resend_door_invite", as: "ticketing_door_invite_resend"
    patch  "ticketing/settings/door/:id",         to: "ticketing_settings#update_door_access", as: "ticketing_door_access_grant"
    delete "ticketing/settings/door/:id",         to: "ticketing_settings#revoke_door_access"
    # Products sold with tickets (bottles for the table), defined once per org.
    get    "ticketing/passes",                    to: "ticket_passes#index",             as: "ticket_passes"
    get    "ticketing/passes/new",                to: "ticket_passes#new",               as: "new_ticket_pass"
    post   "ticketing/passes",                    to: "ticket_passes#create"
    get    "ticketing/passes/:id",                to: "ticket_passes#show",              as: "ticket_pass"
    get    "ticketing/passes/:id/edit",           to: "ticket_passes#edit",              as: "edit_ticket_pass"
    # A season (a subscription): its grid of productions by series, its
    # prices by zone, and its renewal board (Tim, 2026-12-09).
    post   "ticketing/seasons",                   to: "ticket_seasons#create",           as: "ticket_seasons"
    patch  "ticketing/passes/:id/season",         to: "ticket_seasons#update",           as: "ticket_season"
    post   "ticketing/passes/:id/series",         to: "ticket_seasons#add_series",       as: "ticket_season_series_index"
    patch  "ticketing/passes/:id/series/:series_id", to: "ticket_seasons#update_series", as: "ticket_season_series"
    delete "ticketing/passes/:id/series/:series_id", to: "ticket_seasons#remove_series"
    post   "ticketing/passes/:id/productions",    to: "ticket_seasons#add_production",   as: "ticket_season_productions"
    delete "ticketing/passes/:id/productions/:production_id", to: "ticket_seasons#remove_production", as: "ticket_season_production"
    patch  "ticketing/passes/:id/cell",           to: "ticket_seasons#set_cell",         as: "ticket_season_cell"
    get    "ticketing/passes/:id/renewal",        to: "ticket_seasons#renewal",          as: "ticket_pass_renewal_board"
    post   "ticketing/passes/:id/renewal",        to: "ticket_seasons#open_renewal",     as: "ticket_pass_renewal"
    patch  "ticketing/passes/:id/renewal",        to: "ticket_seasons#change_close"
    get    "ticketing/passes/:id/renewal/remind", to: "ticket_seasons#remind_preview",   as: "ticket_pass_renewal_remind"
    post   "ticketing/passes/:id/renewal/remind", to: "ticket_seasons#remind"
    get    "ticketing/passes/:id/renewal/:token/seats", to: "ticket_seasons#find_seats", as: "ticket_pass_renewal_seats"
    post   "ticketing/passes/:id/renewal/:token/seats", to: "ticket_seasons#move_seats"
    post   "ticketing/passes/:id/renewal/:token/not-renewing", to: "ticket_seasons#not_renewing", as: "ticket_pass_renewal_not_renewing"
    patch  "ticketing/passes/:id",                to: "ticket_passes#update"
    delete "ticketing/passes/:id",                to: "ticket_passes#destroy"
    post   "ticketing/passes/:id/holdings/:holding_id/refund", to: "ticket_passes#refund_holding", as: "ticket_pass_holding_refund"
    # Ticket packages: the one page for what is sold around the tickets.
    get    "ticketing/programs",                      to: "ticket_programs#index",      as: "ticket_programs"
    # Memberships (advanced ticketing §2b): levels from a menu of perks, and who's a member.
    # Plans and renewals (Ticketing::PlansPage): payments on saved cards that failed or are coming up.
    get    "ticketing/plans",                         to: "ticket_plans#index",         as: "ticket_plans"
    post   "ticketing/plans/:id/wait",                to: "ticket_plans#wait",          as: "ticket_plan_wait"
    post   "ticketing/plans/:id/end",                 to: "ticket_plans#finish",        as: "ticket_plan_finish"
    post   "ticketing/plans/:id/stop-renewing",       to: "ticket_plans#stop_renewing", as: "ticket_plan_stop_renewing"
    get    "ticketing/memberships",                   to: "ticket_memberships#index",   as: "ticket_memberships"
    post   "ticketing/memberships/levels",            to: "ticket_memberships#create",  as: "ticket_membership_levels"
    # Memberships as three pages (1.7): Members (above), Levels, and Perks.
    get    "ticketing/memberships/levels",            to: "ticket_memberships#levels"
    patch  "ticketing/memberships/levels/order",      to: "ticket_memberships#reorder", as: "ticket_membership_levels_order"
    patch  "ticketing/memberships/levels/:id",        to: "ticket_memberships#update",  as: "ticket_membership_level"
    delete "ticketing/memberships/levels/:id",        to: "ticket_memberships#destroy"
    get    "ticketing/memberships/perks",             to: "ticket_membership_perks#index",   as: "ticket_membership_perks"
    post   "ticketing/memberships/perks",             to: "ticket_membership_perks#create"
    patch  "ticketing/memberships/perks/order",       to: "ticket_membership_perks#reorder", as: "ticket_membership_perks_order"
    patch  "ticketing/memberships/perks/:id",         to: "ticket_membership_perks#update",  as: "ticket_membership_perk"
    delete "ticketing/memberships/perks/:id",         to: "ticket_membership_perks#destroy"
    get    "ticketing/memberships/:token",            to: "ticket_memberships#show",    as: "ticket_membership"
    post   "ticketing/memberships/:token/cancel",     to: "ticket_memberships#cancel",  as: "cancel_ticket_membership"
    post   "ticketing/memberships/:token/refund",     to: "ticket_memberships#refund",  as: "refund_ticket_membership"
    # Gift certificates (TicketGiftCertificate): issued here, spent at checkout.
    get    "ticketing/gift-certificates",         to: "ticket_gift_certificates#index",  as: "ticket_gift_certificates"
    # Batches (1.7): issued together, with a page of what they did, a sheet
    # of eight to print, and a list of codes.
    post   "ticketing/gift-certificates/batches",           to: "ticket_gift_certificate_batches#create",  as: "ticket_gift_certificate_batches"
    get    "ticketing/gift-certificates/batches/:id",       to: "ticket_gift_certificate_batches#show",    as: "ticket_gift_certificate_batch"
    get    "ticketing/gift-certificates/batches/:id/print", to: "ticket_gift_certificate_batches#print",   as: "print_ticket_gift_certificate_batch"
    get    "ticketing/gift-certificates/batches/:id/codes", to: "ticket_gift_certificate_batches#codes",   as: "codes_ticket_gift_certificate_batch"
    patch  "ticketing/gift-certificates/batches/:id/void",  to: "ticket_gift_certificate_batches#void",    as: "void_ticket_gift_certificate_batch"
    # Thank-yous for donors (1.7), set in Donations settings.
    post   "ticketing/donation-thank-yous",        to: "donation_thank_yous#create",  as: "donation_thank_yous"
    patch  "ticketing/donation-thank-yous/enabled", to: "donation_thank_yous#enabled", as: "donation_thank_yous_enabled"
    patch  "ticketing/donation-thank-yous/:id",    to: "donation_thank_yous#update",  as: "donation_thank_you"
    delete "ticketing/donation-thank-yous/:id",    to: "donation_thank_yous#destroy"
    post   "ticketing/gift-certificates",         to: "ticket_gift_certificates#create"
    patch  "ticketing/gift-certificates/:id/void", to: "ticket_gift_certificates#void", as: "ticket_gift_certificate_void"
    patch  "ticketing/gift-certificates/:id/paid", to: "ticket_gift_certificates#record_paid", as: "ticket_gift_certificate_paid"
    get    "ticketing/gift-certificates/:id",       to: "ticket_gift_certificates#show",         as: "ticket_gift_certificate"
    get    "ticketing/gift-certificates/:id/print", to: "ticket_gift_certificates#print",        as: "print_ticket_gift_certificate"
    get    "ticketing/gift-certificates/:id/send",  to: "ticket_gift_certificates#send_preview", as: "send_ticket_gift_certificate"
    post   "ticketing/gift-certificates/:id/send",  to: "ticket_gift_certificates#send_to"
    get    "ticketing/products",                  to: "ticket_products#index",           as: "ticket_products"
    get    "ticketing/products/new",              to: "ticket_products#new",             as: "new_ticket_product"
    post   "ticketing/products",                  to: "ticket_products#create"
    get    "ticketing/products/:id/edit",         to: "ticket_products#edit",            as: "edit_ticket_product"
    patch  "ticketing/products/:id",              to: "ticket_products#update",          as: "ticket_product"
    delete "ticketing/products/:id",              to: "ticket_products#destroy"
    # The Tickets question: where people get tickets for a production (and one date's own link).
    patch  "productions/:id/tickets",             to: "tickets_answers#update",          as: "production_tickets"
    get    "ticketing/shows",                     to: "ticket_listings#index",           as: "ticket_listings"
    # A production's ticketing, set up once for all its dates.
    get    "ticketing/productions/new",           to: "production_ticketings#new",       as: "new_production_ticketing"
    post   "ticketing/productions",               to: "production_ticketings#create",    as: "production_ticketings"
    get    "ticketing/productions/:production_id", to: "production_ticketings#show",     as: "production_ticketing"
    get    "ticketing/productions/:production_id/settings(/:section)", to: "production_ticketings#edit", as: "edit_production_ticketing"
    patch  "ticketing/productions/:production_id/settings/:section", to: "production_ticketings#update", as: "update_production_ticketing"
    # A contractor's box on a production's checkout: the seller's switch, with no amendment (ContractMailingLists).
    patch  "ticketing/productions/:production_id/boxes/:list_id", to: "production_ticketings#offer_box", as: "production_ticketing_box"
    post   "ticketing/productions/:production_id/seat-holds", to: "production_ticketings#create_seat_hold", as: "production_ticketing_seat_holds"
    patch  "ticketing/productions/:production_id/seat-holds/:hold_id", to: "production_ticketings#update_seat_hold", as: "production_ticketing_seat_hold"
    delete "ticketing/productions/:production_id/seat-holds/:hold_id", to: "production_ticketings#destroy_seat_hold"
    post   "ticketing/productions/:production_id/codes", to: "production_ticketings#create_code", as: "production_ticketing_codes"
    get    "ticketing/productions/:production_id/codes/export", to: "production_ticketings#export_codes", as: "production_ticketing_codes_export"
    post   "ticketing/productions/:production_id/codes/import", to: "production_ticketings#import_codes", as: "production_ticketing_codes_import"
    # The production's short links (cocoscout.com/t/CODE): its one code and the named ones.
    get    "ticketing/productions/:production_id/links", to: "short_links#index",  as: "production_ticketing_links"
    post   "ticketing/productions/:production_id/links", to: "short_links#create"
    delete "ticketing/productions/:production_id/links/:id", to: "short_links#destroy", as: "production_ticketing_link"
    post   "ticketing/productions/:production_id/links/:id/new_code", to: "short_links#regenerate", as: "production_ticketing_link_new_code"
    delete "ticketing/productions/:production_id/codes/:code_id", to: "production_ticketings#destroy_code", as: "production_ticketing_code"
    patch  "ticketing/productions/:production_id/codes/:code_id", to: "production_ticketings#update_code"
    get    "ticketing/shows/:id",                 to: "ticket_listings#show"
    get    "ticketing/shows/:id/guests",          to: "ticket_listings#guests",          as: "ticket_listing_guests"
    get    "ticketing/shows/:id/door-list",       to: "ticket_listings#door_list",       as: "ticket_listing_door_list"
    get    "ticketing/shows/:id/comps/new",       to: "ticket_comps#new",                as: "new_ticket_listing_comps"
    # What phones did while working the door with no connection, and what
    # did not add up, for someone to look at.
    get    "ticketing/shows/:id/no-connection",   to: "ticket_door_actions#index",       as: "ticket_listing_door_actions"
    post   "ticketing/shows/:id/no-connection/looked-at", to: "ticket_door_actions#looked_at_all", as: "ticket_listing_door_actions_looked_at"
    post   "ticketing/shows/:id/no-connection/:action_id/looked-at", to: "ticket_door_actions#looked_at", as: "ticket_listing_door_action_looked_at"
    # A date's waitlist: who's waiting, offers out, a note to everyone waiting.
    get    "ticketing/shows/:id/waitlist",        to: "ticket_waitlists#show",           as: "ticket_listing_waitlist"
    post   "ticketing/shows/:id/waitlist/add",    to: "ticket_waitlists#create",         as: "ticket_listing_waitlist_add"
    post   "ticketing/shows/:id/waitlist/note",   to: "ticket_waitlists#send_note",      as: "ticket_listing_waitlist_note"
    post   "ticketing/shows/:id/waitlist/offer",  to: "ticket_waitlists#offer",          as: "ticket_listing_waitlist_offer"
    post   "ticketing/shows/:id/waitlist/:entry_id/offer", to: "ticket_waitlists#offer_one", as: "ticket_listing_waitlist_entry_offer"
    delete "ticketing/shows/:id/waitlist/:entry_id", to: "ticket_waitlists#destroy",     as: "ticket_listing_waitlist_entry"
    # Visibility: who can see a show's (or a whole production's) sales —
    # producers, performers — share, invite, revoke.
    get    "ticketing/shows/:id/visibility",         to: "ticket_sales_viewers#index",   as: "ticket_listing_visibility"
    post   "ticketing/shows/:id/visibility",         to: "ticket_sales_viewers#create"
    post   "ticketing/shows/:id/visibility/invite",  to: "ticket_sales_viewers#invite",  as: "ticket_listing_visibility_invite"
    delete "ticketing/shows/:id/visibility/:viewer_id", to: "ticket_sales_viewers#destroy", as: "ticket_listing_visibility_viewer"
    get    "ticketing/productions/:production_id/visibility",        to: "ticket_sales_viewers#index",  as: "production_ticketing_visibility"
    post   "ticketing/productions/:production_id/visibility",        to: "ticket_sales_viewers#create"
    post   "ticketing/productions/:production_id/visibility/invite", to: "ticket_sales_viewers#invite", as: "production_ticketing_visibility_invite"
    delete "ticketing/productions/:production_id/visibility/:viewer_id", to: "ticket_sales_viewers#destroy", as: "production_ticketing_visibility_viewer"
    post   "ticketing/shows/:id/comps",           to: "ticket_comps#create",             as: "ticket_listing_comps"
    post   "ticketing/shows/:id/comps/preview",   to: "ticket_comps#preview",            as: "ticket_listing_comps_preview"
    # Requests for more comps on a date, decided by the organization (CompRequest).
    post   "ticketing/comp-requests/:id/approve", to: "comp_requests#approve",           as: "approve_comp_request"
    post   "ticketing/comp-requests/:id/decline", to: "comp_requests#decline",           as: "decline_comp_request"
    get    "ticketing/shows/:id/edit(/:section)", to: "ticket_listings#edit",            as: "edit_ticket_listing"
    patch  "ticketing/shows/:id",                 to: "ticket_listings#update",          as: "ticket_listing"
    delete "ticketing/shows/:id",                 to: "ticket_listings#destroy"
    post   "ticketing/shows/:id/status",          to: "ticket_listings#change_status",   as: "ticket_listing_status"
    post   "ticketing/shows/:id/codes",           to: "ticket_listings#create_code",     as: "ticket_listing_codes"
    get    "ticketing/shows/:id/codes/export",    to: "ticket_listings#export_codes",     as: "ticket_listing_codes_export"
    post   "ticketing/shows/:id/codes/import",    to: "ticket_listings#import_codes",     as: "ticket_listing_codes_import"
    delete "ticketing/shows/:id/codes/:code_id",  to: "ticket_listings#destroy_code",    as: "ticket_listing_code"
    patch  "ticketing/shows/:id/codes/:code_id",  to: "ticket_listings#update_code"
    post   "ticketing/shows/:id/refund-buyers",   to: "ticket_listings#cancel",          as: "ticket_listing_cancel"
    patch  "ticketing/shows/:id/outside-sales",   to: "ticket_listings#outside_sales",   as: "ticket_listing_outside_sales"
    # A product paid for outside an order (a bottle bought on Ticket Tailor), added from the show's page (TicketProductAdds).
    post   "ticketing/shows/:id/products",        to: "ticket_listings#add_product",     as: "ticket_listing_products"
    delete "ticketing/shows/:id/products/:item_id", to: "ticket_listings#remove_product", as: "ticket_listing_product"
    # One ticket type on this date: on sale, marked sold out, or hidden.
    patch  "ticketing/shows/:id/tiers/:tier_id/availability", to: "ticket_listings#tier_availability", as: "ticket_listing_tier_availability"
    get    "ticketing/shows/:id/change",          to: "ticket_listings#change_review",   as: "ticket_listing_change"
    post   "ticketing/shows/:id/change",          to: "ticket_listings#tell_change"
    post   "ticketing/shows/:id/change/told",     to: "ticket_listings#mark_change_told", as: "ticket_listing_change_told"
    get    "ticketing/donations",                 to: "ticket_donations#index",          as: "ticket_donations"
    # A nonprofit's (1.6): campaigns, a donation recorded by hand, and the
    # letter each donor gets when the year is over.
    get    "ticketing/donations/campaigns",            to: "donation_campaigns#index",   as: "donation_campaigns"
    post   "ticketing/donations/campaigns",            to: "donation_campaigns#create"
    get    "ticketing/donations/campaigns/:id",        to: "donation_campaigns#show",    as: "donation_campaign"
    patch  "ticketing/donations/campaigns/:id",        to: "donation_campaigns#update"
    delete "ticketing/donations/campaigns/:id",        to: "donation_campaigns#destroy"
    patch  "ticketing/donations/campaigns/:id/where",  to: "donation_campaigns#where",   as: "donation_campaign_where"
    post   "ticketing/donations/campaigns/:id/end",    to: "donation_campaigns#finish",  as: "end_donation_campaign"
    post   "ticketing/donations/campaigns/:id/reopen", to: "donation_campaigns#reopen",  as: "reopen_donation_campaign"
    post   "ticketing/donations/record",               to: "ticket_donations#record",    as: "record_ticket_donation"
    get    "ticketing/donations/letters",              to: "donation_letters#index",     as: "donation_letters"
    get    "ticketing/donations/letters/letter",       to: "donation_letters#show",      as: "donation_letter"
    get    "ticketing/donations/letters/print",        to: "donation_letters#print",     as: "print_donation_letters"
    post   "ticketing/donations/letters/send",         to: "donation_letters#deliver",   as: "send_donation_letters"
    post   "ticketing/donations/letters/test",         to: "donation_letters#test",      as: "test_donation_letter"
    patch  "ticketing/donations/letters/text",         to: "donation_letters#text",      as: "donation_letter_text"
    delete "ticketing/donations/:id",                  to: "ticket_donations#remove",    as: "ticket_donation", constraints: { id: /\d+/ }
    get    "ticketing/donations/sign",            to: "ticket_donations#sign",           as: "ticket_donation_sign"
    post   "ticketing/donations/:id/resend",      to: "ticket_donations#resend",         as: "resend_ticket_donation"
    post   "ticketing/donations/:id/refund",      to: "ticket_donations#refund",         as: "refund_ticket_donation"
    # Patrons (1.7): everyone who purchased or gave, one record per person.
    get    "ticketing/patrons",                   to: "patrons#index",                   as: "patrons"
    get    "ticketing/patrons/search",            to: "patrons#search",                  as: "patrons_search"
    get    "ticketing/patrons/:id",               to: "patrons#show",                    as: "patron"
    delete "ticketing/patrons/:id",               to: "patrons#destroy"
    post   "ticketing/patrons/:id/notes",         to: "patrons#note",                    as: "patron_notes"
    post   "ticketing/patrons/:id/merge",         to: "patrons#merge",                   as: "patron_merge"
    patch  "ticketing/patrons/:id/household",     to: "patrons#household",               as: "patron_household"
    get    "ticketing/orders",                    to: "ticket_orders#index",             as: "ticket_orders"
    get    "ticketing/orders/:id",                to: "ticket_orders#show",              as: "ticket_order"
    get    "ticketing/orders/:id/refund",         to: "ticket_orders#refund_review",     as: "ticket_order_refund"
    get    "ticketing/orders/:id/refund/quote",   to: "ticket_orders#refund_quote",      as: "ticket_order_refund_quote"
    post   "ticketing/orders/:id/refund",         to: "ticket_orders#refund"
    post   "ticketing/orders/:id/refund/top-up",  to: "ticket_orders#refund_top_up",     as: "ticket_order_refund_top_up"
    post   "ticketing/orders/:id/resend",         to: "ticket_orders#resend",            as: "ticket_order_resend"
    # Transferring tickets (1.7): a manager transfers a ticket for a buyer, and takes one back.
    post   "ticketing/orders/:order_id/transfers",               to: "ticket_transfers#create",    as: "ticket_order_transfers"
    post   "ticketing/orders/:order_id/transfers/:id/take-back", to: "ticket_transfers#take_back", as: "ticket_order_transfer_take_back"
    patch  "ticketing/orders/:id/email",          to: "ticket_orders#update_email",      as: "ticket_order_email"
    get    "ticketing/orders/:id/move",           to: "ticket_orders#exchange_review",   as: "ticket_order_exchange"
    post   "ticketing/orders/:id/move",           to: "ticket_orders#exchange"
    # Change this comp, and remove it: a manager's, from the guest list and the order (TicketComps).
    patch  "ticketing/orders/:id/comp",           to: "ticket_orders#change_comp",       as: "ticket_order_comp"
    delete "ticketing/orders/:id/comp",           to: "ticket_orders#remove_comp"
    delete "ticketing/orders/:id/upgrades/:upgrade_id", to: "ticket_orders#cancel_upgrade",  as: "ticket_order_upgrade"
    post   "ticketing/orders/:id/upgrades/:upgrade_id/retry", to: "ticket_orders#retry_upgrade", as: "ticket_order_upgrade_retry"
    # The CocoScout balance is part of Books (Money → Books → Balance).
    get    "money/books/balance",                 to: "ticket_balance#show",             as: "ticket_balance"
    post   "money/books/balance/withdraw",        to: "ticket_balance#withdraw",         as: "ticket_balance_withdraw"
    post   "money/books/balance/top-up",          to: "ticket_balance#top_up",           as: "ticket_balance_top_up"
    patch  "money/books/balance/auto-withdraw",   to: "ticket_balance#update_auto_withdraw", as: "ticket_balance_auto_withdraw"
    # Sales tax lives under Money → Taxes (Tim, 2026-11-28): the page, each
    # return's walk-through, and where each tax is paid. The helper names
    # are the ones every link already used; the old Ticketing address forwards.
    get    "money/taxes/sales-tax",                 to: "ticket_taxes#show",             as: "ticket_taxes"
    get    "money/taxes/sales-tax/tickets",         to: "ticket_taxes#tickets",          as: "ticket_tax_exemption"
    patch  "money/taxes/sales-tax/tickets",         to: "ticket_taxes#answer_tickets"
    patch  "money/taxes/sales-tax/tickets/scope",   to: "ticket_taxes#exempt_scope",     as: "ticket_tax_exemption_scope"
    post   "money/taxes/sales-tax/paid",            to: "ticket_taxes#mark_paid",        as: "ticket_tax_remittances"
    delete "money/taxes/sales-tax/paid/:id",        to: "ticket_taxes#unmark_paid",      as: "ticket_tax_remittance"
    get    "money/taxes/sales-tax/returns/:period", to: "ticket_taxes#tax_return",       as: "ticket_tax_return", constraints: { period: /\d{4}(-(\d{2}|Q[1-4]))?/ }
    post   "money/taxes/sales-tax/returns/:period", to: "ticket_taxes#pay_return",       constraints: { period: /\d{4}(-(\d{2}|Q[1-4]))?/ }
    delete "money/taxes/sales-tax/returns/:period", to: "ticket_taxes#unpay_return",     constraints: { period: /\d{4}(-(\d{2}|Q[1-4]))?/ }
    post   "money/taxes/sales-tax/schedules",       to: "ticket_taxes#save_schedule",    as: "ticket_tax_schedules"
    delete "money/taxes/sales-tax/schedules/:id",   to: "ticket_taxes#destroy_schedule", as: "ticket_tax_schedule"
    get    "ticketing/taxes", to: redirect { |params, request|
      format = params[:format].present? ? ".#{params[:format]}" : ""
      query = request.query_string.present? ? "?#{request.query_string}" : ""
      "/manage/money/taxes/sales-tax#{format}#{query}"
    }
    # A date's seat map and its holds (advanced ticketing §1).
    get    "ticketing/shows/:id/seats",                    to: "ticket_seat_maps#show",         as: "ticket_listing_seats"
    post   "ticketing/shows/:id/seats/holds",              to: "ticket_seat_maps#create_hold",  as: "ticket_listing_seat_holds"
    delete "ticketing/shows/:id/seats/holds/:hold_id",     to: "ticket_seat_maps#release_hold", as: "ticket_listing_seat_hold"
    post   "ticketing/shows/:id/seats/move",               to: "ticket_seat_maps#move",         as: "ticket_listing_seat_move"
    post   "ticketing/shows/:id/seats/comps",              to: "ticket_seat_maps#comp",         as: "ticket_listing_seat_comps"
    post   "ticketing/shows/:id/seats/sell",               to: "ticket_seat_maps#sell",         as: "ticket_listing_seat_sell"
    post   "ticketing/shows/:id/seats/access",             to: "ticket_seat_maps#access",       as: "ticket_listing_seat_access"
    # Group sales (advanced ticketing §3): a date's blocks of seats on invoices.
    # Group sales: every group on one board; a group's own page lives on its date.
    get    "ticketing/group-sales",                        to: "ticket_group_sales#index",      as: "ticket_group_sales"
    get    "ticketing/group-sales/choose-date",            to: "ticket_group_sales#choose_date", as: "ticket_group_sales_choose_date"
    post   "ticketing/shows/:id/groups/:token/send",       to: "ticket_group_bookings#send_invoice", as: "send_ticket_listing_group"
    post   "ticketing/shows/:id/groups/:token/payment",    to: "ticket_group_bookings#payment",  as: "payment_ticket_listing_group"
    get    "ticketing/shows/:id/groups/:token/seats",      to: "ticket_group_bookings#seats",    as: "seats_ticket_listing_group"
    post   "ticketing/shows/:id/groups/:token/seats",      to: "ticket_group_bookings#move_seats"
    patch  "ticketing/shows/:id/groups/:token",            to: "ticket_group_bookings#update"
    get    "ticketing/shows/:id/groups",                   to: "ticket_group_bookings#index",   as: "ticket_listing_groups"
    get    "ticketing/shows/:id/groups/new",               to: "ticket_group_bookings#new",     as: "new_ticket_listing_group"
    post   "ticketing/shows/:id/groups",                   to: "ticket_group_bookings#create"
    get    "ticketing/shows/:id/groups/:token",            to: "ticket_group_bookings#show",    as: "ticket_listing_group"
    post   "ticketing/shows/:id/groups/:token/issue",      to: "ticket_group_bookings#issue",   as: "issue_ticket_listing_group"
    post   "ticketing/shows/:id/groups/:token/release",    to: "ticket_group_bookings#release", as: "release_ticket_listing_group"
    patch  "ticketing/shows/:id/groups/:token/names",      to: "ticket_group_bookings#names",   as: "names_ticket_listing_group"

    # Staffing → Availability: the whole staff's availability on a month calendar.
    get   "staffing/availability",                to: "staffing/availability#index",     as: "staffing_availability"
    get   "staffing/availability/day/:date",      to: "staffing/availability#day",       as: "staffing_availability_day"
    post  "staffing/availability/nudge",          to: "staffing/availability#nudge",     as: "staffing_availability_nudge"
    get   "staffing/pay",                         to: "staffing/pay#new",                as: "staffing_pay"
    post  "staffing/pay",                         to: "staffing/pay#create",             as: "create_staffing_pay"
    patch "staffing/pay/draft",                   to: "staffing/pay#save_draft",         as: "staffing_pay_draft"
    # Stipends (Tim, 2026-12-11): a fixed amount paid to someone on staff on a
    # schedule. Their rules are in Staffing settings → Stipends.
    get   "staffing/stipends",                    to: "staffing/stipends#index",         as: "staffing_stipends"
    get   "staffing/stipends/new",                to: "staffing/stipends#new",           as: "new_staffing_stipend"
    post  "staffing/stipends",                    to: "staffing/stipends#create"
    get   "staffing/stipends/:id",                to: "staffing/stipends#show",          as: "staffing_stipend"
    get   "staffing/stipends/:id/edit",           to: "staffing/stipends#edit",          as: "edit_staffing_stipend"
    patch "staffing/stipends/:id",                to: "staffing/stipends#update"
    post  "staffing/stipends/:id/amount",         to: "staffing/stipends#change_amount", as: "amount_staffing_stipend"
    post  "staffing/stipends/:id/pause",          to: "staffing/stipends#pause",         as: "pause_staffing_stipend"
    post  "staffing/stipends/:id/resume",         to: "staffing/stipends#resume",        as: "resume_staffing_stipend"
    post  "staffing/stipends/:id/end",            to: "staffing/stipends#end_stipend",   as: "end_staffing_stipend"
    patch "staffing/stipend-payments/:id/approve",      to: "staffing/stipend_payments#approve",      as: "approve_staffing_stipend_payment"
    patch "staffing/stipend-payments/:id/send-back",    to: "staffing/stipend_payments#send_back",    as: "send_back_staffing_stipend_payment"
    patch "staffing/stipend-payments/:id/skip",         to: "staffing/stipend_payments#skip",         as: "skip_staffing_stipend_payment"
    patch "staffing/stipend-payments/:id/paid-offline", to: "staffing/stipend_payments#paid_offline", as: "paid_offline_staffing_stipend_payment"
    patch "staffing/stipend-payments/:id/restore",      to: "staffing/stipend_payments#restore",      as: "restore_staffing_stipend_payment"
    patch "staffing/stipend-payments/:id/amount",       to: "staffing/stipend_payments#change_amount", as: "amount_staffing_stipend_payment"
    get   "staffing/timesheets",                  to: "staffing/timesheets#index",       as: "staffing_timesheets"
    patch "staffing/timesheets/approve",          to: "staffing/timesheets#approve",     as: "approve_staffing_timesheets"
    get   "staffing/timesheets/approved",         to: "staffing/timesheets#approved",    as: "approved_staffing_timesheets"
    get   "staffing/timesheets/:id/edit",         to: "staffing/timesheets#edit",        as: "edit_staffing_timesheet"
    patch "staffing/timesheets/:id/unapprove",    to: "staffing/timesheets#unapprove",   as: "unapprove_staffing_timesheet"
    patch "staffing/timesheets/:id/reapprove",    to: "staffing/timesheets#reapprove",   as: "reapprove_staffing_timesheet"
    patch "staffing/timesheets/:id/mark_paid_offline",   to: "staffing/timesheets#mark_paid_offline",   as: "mark_paid_offline_staffing_timesheet"
    patch "staffing/timesheets/:id/unmark_paid_offline", to: "staffing/timesheets#unmark_paid_offline", as: "unmark_paid_offline_staffing_timesheet"
    patch "staffing/timesheets/:id",              to: "staffing/timesheets#update",      as: "staffing_timesheet"
    delete "staffing/timesheets/:id",             to: "staffing/timesheets#reject",      as: "reject_staffing_timesheet"
    post "staffing/finalize",                     to: "staffing#finalize",               as: "finalize_staffing"
    patch "staffing/shows/:id/coverage-exempt",   to: "staffing#toggle_show_coverage_exempt", as: "staffing_show_coverage_exempt"
    patch "staffing/shows/:id/service",           to: "staffing#update_show_service",          as: "staffing_show_service"
    post  "staffing/scheduling/service-shifts",   to: "staffing#add_service_shifts",           as: "add_staffing_service_shifts"
    get  "staffing/house_roles",                  to: "staffing/house_roles#index",      as: "staffing_house_roles"
    get  "staffing/house_roles/editor",           to: "staffing/house_roles#editor",     as: "staffing_house_roles_editor"
    post "staffing/house_roles",                  to: "staffing/house_roles#create",     as: "create_staffing_house_role"
    patch  "staffing/house_roles/:id",            to: "staffing/house_roles#update",     as: "update_staffing_house_role"
    delete "staffing/house_roles/:id",            to: "staffing/house_roles#destroy",    as: "destroy_staffing_house_role"

    # Departments — a managed list, edited in a modal (Turbo-frame).
    get    "staffing/departments",                to: "staffing/departments#index",      as: "staffing_departments"
    post   "staffing/departments",                to: "staffing/departments#create"
    delete "staffing/departments/:id",            to: "staffing/departments#destroy",    as: "staffing_department"

    # Staffing settings — org-level config (the employee agreement, etc.)
    get    "staffing/settings",                   to: "staffing/settings#show",          as: "staffing_settings"
    patch  "staffing/settings",                   to: "staffing/settings#update"
    get    "staffing/settings/:section",          to: "staffing/settings#show",          as: "staffing_settings_section"
    get    "staffing/agreement-templates/new",    to: "staffing/agreement_templates#new",     as: "new_staffing_agreement_template"
    post   "staffing/agreement-templates",        to: "staffing/agreement_templates#create",  as: "staffing_agreement_templates"
    get    "staffing/agreement-templates/:id/edit",    to: "staffing/agreement_templates#edit",    as: "edit_staffing_agreement_template"
    patch  "staffing/agreement-templates/:id",    to: "staffing/agreement_templates#update",  as: "staffing_agreement_template"
    delete "staffing/agreement-templates/:id",    to: "staffing/agreement_templates#destroy"

    get "staffing/staff",                        to: "staffing/staff#index",            as: "staffing_staff"
    # Gusto-style add-staff wizard (the primary "add a staff member" flow).
    # Multi-step, matching the show/contract wizard model (session-backed state).
    # One focused question per step: Details -> Job -> Manager -> Start -> Pay -> Roles.
    get    "staffing/staff/onboard",            to: "staffing/staff_wizard#details",      as: "new_staffing_staff_wizard"
    post   "staffing/staff/onboard/details",    to: "staffing/staff_wizard#save_details", as: "save_details_staffing_staff_wizard"
    get    "staffing/staff/onboard/job",        to: "staffing/staff_wizard#job",          as: "job_staffing_staff_wizard"
    post   "staffing/staff/onboard/job",        to: "staffing/staff_wizard#save_job",     as: "save_job_staffing_staff_wizard"
    get    "staffing/staff/onboard/manager",    to: "staffing/staff_wizard#manager",      as: "manager_staffing_staff_wizard"
    post   "staffing/staff/onboard/manager",    to: "staffing/staff_wizard#save_manager", as: "save_manager_staffing_staff_wizard"
    get    "staffing/staff/onboard/start",      to: "staffing/staff_wizard#start",        as: "start_staffing_staff_wizard"
    post   "staffing/staff/onboard/start",      to: "staffing/staff_wizard#save_start",   as: "save_start_staffing_staff_wizard"
    get    "staffing/staff/onboard/roles",      to: "staffing/staff_wizard#roles",        as: "roles_staffing_staff_wizard"
    post   "staffing/staff/onboard/roles",      to: "staffing/staff_wizard#save_roles",   as: "save_roles_staffing_staff_wizard"
    get    "staffing/staff/onboard/review",     to: "staffing/staff_wizard#review",       as: "review_staffing_staff_wizard"
    post   "staffing/staff/onboard/review",     to: "staffing/staff_wizard#save_review",  as: "staffing_staff_wizard"
    get    "staffing/staff/onboard/invite",        to: "staffing/staff_wizard#invite",       as: "invite_staffing_staff_wizard"
    post   "staffing/staff/onboard/invite",        to: "staffing/staff_wizard#save_invite",  as: "save_invite_staffing_staff_wizard"
    post   "staffing/staff/onboard/invite/select", to: "staffing/staff_wizard#select_invite_person", as: "select_invite_person_staffing_staff_wizard"
    post   "staffing/staff/onboard/invite/new",    to: "staffing/staff_wizard#invite_new_person",    as: "invite_new_person_staffing_staff_wizard"
    post   "staffing/staff/onboard/invite/clear",  to: "staffing/staff_wizard#clear_invite_person",  as: "clear_invite_person_staffing_staff_wizard"
    get    "staffing/staff/onboard/agreement",  to: "staffing/staff_wizard#agreement",    as: "agreement_staffing_staff_wizard"
    post   "staffing/staff/onboard/agreement",  to: "staffing/staff_wizard#save_agreement", as: "save_agreement_staffing_staff_wizard"
    get    "staffing/staff/onboard/tax-info",   to: "staffing/staff_wizard#tax_info",     as: "tax_info_staffing_staff_wizard"
    post   "staffing/staff/onboard/tax-info",   to: "staffing/staff_wizard#save_tax_info", as: "save_tax_info_staffing_staff_wizard"
    get    "staffing/staff/onboard/send",       to: "staffing/staff_wizard#send_step",    as: "send_staffing_staff_wizard"
    post   "staffing/staff/onboard/send",       to: "staffing/staff_wizard#save_send",    as: "save_send_staffing_staff_wizard"
    delete "staffing/staff/onboard/cancel",     to: "staffing/staff_wizard#cancel",       as: "cancel_staffing_staff_wizard"
    post "staffing/staff",                        to: "staffing/staff#create",           as: "create_staffing_staff"
    get  "staffing/staff/:id/edit",               to: "staffing/staff#edit",             as: "edit_staffing_staff"
    patch  "staffing/staff/:id",                  to: "staffing/staff#update",           as: "update_staffing_staff"
    post   "staffing/staff/:id/invite",           to: "staffing/staff#invite",           as: "invite_staffing_staff"
    delete "staffing/staff/:id",                  to: "staffing/staff#destroy",          as: "destroy_staffing_staff"
    post   "staffing/staff/:id/reactivate",       to: "staffing/staff#reactivate",       as: "reactivate_staffing_staff"

    # Staffing → Taxes: a W-9 from every staff member (they're all
    # contractors). :id is the staff member. The 1099s built from them are in
    # Money → Taxes (Manage::Tax1099sController), for everyone paid.
    get    "staffing/taxes",                      to: "staffing/taxes#index",            as: "staffing_taxes"
    post   "staffing/taxes/w9/request",           to: "staffing/taxes#request_w9s",      as: "request_w9s_staffing_taxes"
    post   "staffing/taxes/w9/:id/request",       to: "staffing/taxes#request_w9",       as: "request_w9_staffing_tax"
    get    "staffing/taxes/w9/:id",               to: "staffing/taxes#w9",               as: "w9_staffing_tax"
    post   "staffing/taxes/w9/:id/upload",        to: "staffing/taxes#upload_w9",        as: "upload_w9_staffing_tax"
    # Where the 1099s' file and PDFs used to be.
    get    "staffing/taxes/1099s",                to: redirect { |_params, request|
      query = request.query_string.present? ? "?#{request.query_string}" : ""
      "/manage/money/taxes/1099s#{'/irs-file.csv' if request.path.end_with?('.csv')}#{query}"
    }
    get    "staffing/taxes/1099s/:id",            to: redirect("/manage/money/taxes/1099s/forms/%{id}")

    # Shift CRUD + assignment lives at the staffing root (no longer scoped to /schedule).
    post   "staffing/shifts",                     to: "staffing/shifts#create",          as: "create_staffing_shift"
    patch  "staffing/shifts/:id",                 to: "staffing/shifts#update",          as: "update_staffing_shift"
    delete "staffing/shifts/:id",                 to: "staffing/shifts#destroy",         as: "destroy_staffing_shift"
    get    "staffing/shifts/:id/pay",             to: "staffing/shifts#pay",             as: "staffing_shift_pay"
    post   "staffing/shifts/:id/assign",          to: "staffing/shifts#assign",          as: "assign_staffing_shift"
    delete "staffing/shifts/:id/unassign/:person_id",
                                                  to: "staffing/shifts#unassign",        as: "unassign_staffing_shift"
    post   "staffing/shifts/:id/split",           to: "staffing/shifts#split",           as: "split_staffing_shift"
    post   "staffing/shifts/:id/merge",           to: "staffing/shifts#merge",           as: "merge_staffing_shift"
    # A shift someone can't make: where the manager finds cover (ShiftVacancy).
    get    "staffing/vacancies/:id",              to: "staffing/vacancies#show",         as: "staffing_vacancy"
    post   "staffing/vacancies/:id/send_invitations", to: "staffing/vacancies#send_invitations", as: "send_invitations_staffing_vacancy"
    post   "staffing/vacancies/:id/cancel",       to: "staffing/vacancies#cancel",       as: "cancel_staffing_vacancy"
    post   "staffing/vacancies/:id/reclaim",      to: "staffing/vacancies#reclaim",      as: "reclaim_staffing_vacancy"
    post   "staffing/vacancies/:id/tell_cover",   to: "staffing/vacancies#tell_cover",   as: "tell_cover_staffing_vacancy"
    # A show canceled, taken away or moved: tell its cast and staff
    # (docs/show_change_notices_plan.md).
    post "show-changes/canceled/:show_id", to: "show_changes#for_canceled_show", as: "tell_canceled_show"
    get  "show-changes/:batch",            to: "show_changes#show",              as: "show_changes"
    post "show-changes/:batch/tell",       to: "show_changes#tell",              as: "tell_show_changes"
    post "show-changes/:batch/close",      to: "show_changes#close",             as: "close_show_changes"
    # Legacy /staffing/schedule URLs redirect to the scheduling sub-section.
    get "staffing/schedule", to: redirect("/manage/staffing/scheduling")

    # Org-level Documents hub — every document the manager can edit, across all
    # of their productions. Create-new here picks a production first; show/edit
    # then live under the production-scoped documents controller.
    get  "documents",     to: "org_documents#index",  as: "org_documents"
    get  "documents/new", to: "org_documents#new",    as: "new_org_document"
    post "documents",     to: "org_documents#create", as: "org_documents_create"

    # Money / Payouts section - org-level
    get "money", to: "money#index", as: "money_index"
    get "money/books", to: "books#show", as: "money_books"
    get "money/books/download", to: "books#download", as: "money_books_download"
    # Books starts with its categories: a few questions, a recommended list, an acknowledgment.
    get   "money/books/setup", to: "books_setup#show",   as: "money_books_setup"
    patch "money/books/setup", to: "books_setup#update"
    # Books' sections, each its own page under the Books landing page
    # (Tim, 2026-11-02: sections, the way Money has them, not tabs).
    get "money/books/:section", to: "books#show", as: "money_books_section", constraints: { section: /accounts|entries|shows|checks/ }
    # A nonprofit's funds (1.6): money given for a purpose.
    get    "money/books/funds",     to: "funds#index",   as: "money_funds"
    post   "money/books/funds",     to: "funds#create"
    patch  "money/books/funds/:id", to: "funds#update",  as: "money_fund"
    delete "money/books/funds/:id", to: "funds#destroy"
    get  "money/books/statements", to: "books_statements#show", as: "money_statements"
    get  "money/books/statements/ledger", to: "books_statements#ledger", as: "money_statements_ledger"
    post "money/books/statements/lock", to: "books_statements#lock", as: "money_statements_lock"
    patch "money/books/statements/functions", to: "books_statements#functions", as: "money_statement_functions"
    # A nonprofit's (1.6): the board packet and the Form 990 summary.
    get   "money/books/board", to: "board_packets#show", as: "money_board"
    patch "money/books/board", to: "board_packets#choose"
    get   "money/books/board/packet", to: "board_packets#packet", as: "money_board_packet"
    post  "money/books/board/email", to: "board_packets#deliver", as: "money_board_email"
    get   "money/books/board/form-990/:part", to: "board_packets#part", as: "money_form990_part", constraints: { part: /one|two|three/ }
    post "money/books/statements/unlock", to: "books_statements#unlock", as: "money_statements_unlock"
    # Money → Taxes: the one place for every tax (Tim, 2026-11-28): the hub,
    # then a page each for 1099s and W-9s, sales tax, and the year summary.
    get  "money/taxes",      to: "taxes#index",      as: "money_taxes"
    get  "money/taxes/year", to: "books_taxes#show", as: "money_tax_year"
    # The year summary used to live at Money → Books → Taxes.
    get  "money/books/taxes", to: redirect { |params, request|
      format = params[:format].present? ? ".#{params[:format]}" : ""
      query = request.query_string.present? ? "?#{request.query_string}" : ""
      "/manage/money/taxes/year#{format}#{query}"
    }
    # 1099s and W-9s for everyone the organization paid (Manage::Tax1099sController).
    # Its other routes go here, between these two comments.
    get  "money/taxes/1099s",                   to: "tax1099s#index",  as: "money_tax_1099s"
    get  "money/taxes/1099s/people/:person_id", to: "tax1099s#person", as: "money_tax_1099s_person"
    # The year's 1099s: create the drafts, send the reviewed ones, mark the
    # sent ones filed, and the one file to file from.
    post   "money/taxes/1099s/create",        to: "tax1099s#create_forms",   as: "create_money_tax_1099s"
    post   "money/taxes/1099s/send",          to: "tax1099s#deliver_ready",  as: "deliver_ready_money_tax_1099s"
    post   "money/taxes/1099s/filed",         to: "tax1099s#mark_all_filed", as: "mark_all_filed_money_tax_1099s"
    post   "money/taxes/1099s/w9-reminders",  to: "tax1099s#remind_w9s",     as: "remind_w9s_money_tax_1099s"
    get    "money/taxes/1099s/irs-file",      to: "tax1099s#irs_file",       as: "irs_file_money_tax_1099s"
    # One person: their W-9, and creating their 1099.
    get    "money/taxes/1099s/people/:person_id/w9",         to: "tax1099s#w9",          as: "w9_money_tax_1099s_person"
    post   "money/taxes/1099s/people/:person_id/w9-request", to: "tax1099s#request_w9",  as: "request_w9_money_tax_1099s_person"
    post   "money/taxes/1099s/people/:person_id/create",     to: "tax1099s#create_form", as: "create_money_tax_1099s_person"
    # One 1099 (:id): its two copies as PDFs, and its steps.
    get    "money/taxes/1099s/forms/:id",                to: "tax1099s#form",           as: "money_tax_1099"
    get    "money/taxes/1099s/forms/:id/recipient-copy", to: "tax1099s#recipient_copy", as: "recipient_copy_money_tax_1099"
    patch  "money/taxes/1099s/forms/:id",                to: "tax1099s#update",         as: "update_money_tax_1099"
    post   "money/taxes/1099s/forms/:id/review",         to: "tax1099s#review",         as: "review_money_tax_1099"
    post   "money/taxes/1099s/forms/:id/send",           to: "tax1099s#deliver",        as: "deliver_money_tax_1099"
    post   "money/taxes/1099s/forms/:id/mailed",         to: "tax1099s#mark_mailed",    as: "mark_mailed_money_tax_1099"
    post   "money/taxes/1099s/forms/:id/filed",          to: "tax1099s#mark_filed",     as: "mark_filed_money_tax_1099"
    post   "money/taxes/1099s/forms/:id/correct",        to: "tax1099s#correct",        as: "correct_money_tax_1099"
    delete "money/taxes/1099s/forms/:id",                to: "tax1099s#void",           as: "void_money_tax_1099"
    # End of the 1099s and W-9s routes.
    get  "money/files/:id", to: "money_files#show", as: "money_file"
    get  "money/books/bank", to: "bank_statements#show", as: "money_bank"
    post "money/books/bank", to: "bank_statements#create", as: "money_bank_import"
    post "money/books/bank/lines/:id/match",  to: "bank_statements#match",  as: "match_money_bank_line"
    post "money/books/bank/lines/:id/ignore", to: "bank_statements#ignore", as: "ignore_money_bank_line"
    post "money/books/bank/lines/:id/reopen", to: "bank_statements#reopen", as: "reopen_money_bank_line"
    post "money/books/bank/lines/match-all", to: "bank_statements#match_all", as: "match_all_money_bank_lines"
    delete "money/books/bank/statements/:id", to: "bank_statements#destroy", as: "money_bank_statement"
    # Bank rules (a page of their own, Tim 2026-11-03): a phrase in the
    # bank's description records or ignores the line. Sorting takes what's
    # waiting one payee, then one line, at a time.
    get    "money/books/bank/rules",         to: "bank_rules#index",   as: "money_bank_rules"
    get    "money/books/bank/rules/new",     to: "bank_rules#new",     as: "new_money_bank_rule"
    get    "money/books/bank/rules/preview", to: "bank_rules#preview", as: "preview_money_bank_rules"
    get    "money/books/bank/rules/export",  to: "bank_rules#export",  as: "export_money_bank_rules"
    post   "money/books/bank/rules/import",  to: "bank_rules#import",  as: "import_money_bank_rules"
    post   "money/books/bank/rules/apply",   to: "bank_rules#apply",   as: "apply_money_bank_rules"
    post   "money/books/bank/rules",         to: "bank_rules#create"
    get    "money/books/bank/rules/:id/edit", to: "bank_rules#edit",   as: "edit_money_bank_rule"
    patch  "money/books/bank/rules/:id",     to: "bank_rules#update",  as: "money_bank_rule"
    delete "money/books/bank/rules/:id",     to: "bank_rules#destroy"
    get    "money/books/bank/sort",          to: "bank_sort#show",     as: "money_bank_sort"
    post   "money/books/bank/sort/payee",    to: "bank_sort#payee",    as: "money_bank_sort_payee"
    post   "money/books/bank/sort/line",     to: "bank_sort#line",     as: "money_bank_sort_line"
    delete "money/books/bank/sort",          to: "bank_sort#stop"
    # Money recorded by hand: the sheet, a recorded entry's page, change, remove.
    get    "money/books/record",            to: "money_records#new",     as: "new_money_record"
    post   "money/books/record",            to: "money_records#create",  as: "money_records"
    get    "money/books/records/:id",       to: "money_records#show",    as: "money_record"
    get    "money/books/records/:id/edit",  to: "money_records#edit",    as: "edit_money_record"
    patch  "money/books/records/:id",       to: "money_records#update"
    delete "money/books/records/:id",       to: "money_records#destroy"
    # Settle up: one worksheet per day that had money in it (Books V1.3).
    get   "money/settle-up", to: "settlement_days#index", as: "money_settle_up"
    get   "money/settle-up/:date", to: "settlement_days#show", as: "money_settle_up_day", constraints: { date: /\d{4}-\d{2}-\d{2}/ }
    post  "money/settle-up/:date/settle", to: "settlement_days#settle", as: "settle_money_settle_up_day", constraints: { date: /\d{4}-\d{2}-\d{2}/ }
    post  "money/settle-up/:date/reopen", to: "settlement_days#reopen", as: "reopen_money_settle_up_day", constraints: { date: /\d{4}-\d{2}-\d{2}/ }
    patch "money/settle-up/:date/shows/:show_id/check", to: "settlement_days#check_show", as: "check_show_money_settle_up_day", constraints: { date: /\d{4}-\d{2}-\d{2}/ }
    patch "money/settle-up/:date/shows/:show_id/no-revenue", to: "settlement_days#no_revenue", as: "no_revenue_money_settle_up_day", constraints: { date: /\d{4}-\d{2}-\d{2}/ }
    patch "money/settle-up/:date/register/check", to: "settlement_days#check_register", as: "check_register_money_settle_up_day", constraints: { date: /\d{4}-\d{2}-\d{2}/ }
    patch "money/settle-up/:date/tips", to: "settlement_days#tips", as: "tips_money_settle_up_day", constraints: { date: /\d{4}-\d{2}-\d{2}/ }
    post  "money/settle-up/:date/tips/preview", to: "settlement_days#tips_preview", as: "tips_preview_money_settle_up_day", constraints: { date: /\d{4}-\d{2}-\d{2}/ }
    # Paying people from the day (Tim, 2026-11-04): a show's calculation, and each line's choice.
    patch "money/settle-up/:date/shows/:show_id/calculation", to: "settlement_days#choose_calculation", as: "choose_calculation_money_settle_up_day", constraints: { date: /\d{4}-\d{2}-\d{2}/ }
    patch "money/settle-up/:date/shows/:show_id/calculate", to: "settlement_days#calculate_show", as: "calculate_show_money_settle_up_day", constraints: { date: /\d{4}-\d{2}-\d{2}/ }
    patch "money/settle-up/:date/shows/:show_id/lines/:line_id", to: "settlement_days#pay_line", as: "pay_line_money_settle_up_day", constraints: { date: /\d{4}-\d{2}-\d{2}/ }
    post "money/refresh", to: "money#refresh", as: "refresh_money"
    # Money settings — org-level config. Fixed sub-paths before the :section catch-all.
    get    "money/settings", to: "money_settings#show", as: "money_settings"
    patch  "money/settings/offline-methods", to: "money_settings#update_offline_methods", as: "money_settings_offline_methods"
    patch  "money/settings/notifications", to: "money_settings#update_notifications", as: "money_settings_notifications"
    patch  "money/settings/settle-up", to: "money_settings#update_settle_up", as: "money_settings_settle_up"
    patch  "money/settings/tips", to: "money_settings#update_tips", as: "money_settings_tips"
    patch  "money/settings/payout-runs", to: "money_settings#update_payout_runs", as: "money_settings_payout_runs"
    post   "money/settings/ticket-sources", to: "money_settings#create_ticket_source", as: "money_settings_ticket_sources"
    patch  "money/settings/ticket-sources/:id", to: "money_settings#update_ticket_source", as: "money_settings_ticket_source"
    delete "money/settings/ticket-sources/:id", to: "money_settings#archive_ticket_source"
    patch  "money/settings/ticket-sources/:id/restore", to: "money_settings#restore_ticket_source", as: "money_settings_restore_ticket_source"
    post   "money/settings/categories", to: "money_settings#create_category", as: "money_settings_categories"
    delete "money/settings/categories/:id", to: "money_settings#archive_category", as: "money_settings_category"
    patch  "money/settings/categories/:id/restore", to: "money_settings#restore_category", as: "money_settings_restore_category"
    get    "money/settings/:section", to: "money_settings#show", as: "money_settings_section"
    get "money/financials", to: "money_financials#index", as: "money_financials"
    # Must precede the :production_id routes so "all" isn't eaten as an id.
    get "money/financials/all", to: "money_financials#all", as: "money_all_financials"
    # Slim inline accordion of a production's revenue events (Turbo-frame, lazy).
    get "money/financials/:production_id/events", to: "money_financials#events", as: "money_production_financial_events"
    get "money/financials/:production_id", to: "money_financials#index", as: "money_production_financials"
    # Payout runs: pay everyone with a connected bank at once (Stripe Connect).
    get    "money/payout-runs",              to: "payout_batches#index",            as: "payout_batches"
    post   "money/payout-runs/funding",      to: "payout_batches#connect_funding",  as: "connect_payout_funding"
    get    "money/payout-runs/funding/return", to: "payout_batches#funding_return", as: "payout_funding_return"
    delete "money/payout-runs/funding",      to: "payout_batches#remove_funding",   as: "remove_payout_funding"
    get  "money/payout-runs/new",  to: "payout_batches#new",    as: "new_payout_batch"
    post "money/payout-runs",      to: "payout_batches#create", as: "create_payout_batch"
    get  "money/payout-runs/:id",  to: "payout_batches#show",   as: "payout_batch"
    get  "money/payout-runs/:id/progress", to: "payout_batches#progress", as: "payout_batch_progress"
    post "money/payout-runs/:id/fund", to: "payout_batches#fund", as: "fund_payout_batch"
    post "money/payout-runs/:id/pay-remaining", to: "payout_batches#pay_remaining", as: "pay_remaining_payout_batch"
    post "money/payout-runs/:id/pay-rest", to: "payout_batches#pay_rest", as: "pay_rest_payout_batch"
    patch "money/payout-runs/:id/pay-order", to: "payout_batches#update_pay_order", as: "pay_order_payout_batch"
    patch "money/payout-runs/:id/bank-day", to: "payout_batches#update_bank_day", as: "bank_day_payout_batch"
    post "money/payout-runs/:id/close-out", to: "payout_batches#close_out", as: "close_out_payout_batch"
    post "money/bank-setup-emails", to: "bank_setup_emails#create", as: "bank_setup_emails"
    # Dev-only escape hatch (the action 404s outside development).
    post "money/payout-runs/:id/simulate-funding", to: "payout_batches#simulate_funding", as: "simulate_funding_payout_batch"
    delete "money/payout-runs/:id", to: "payout_batches#destroy"
    delete "money/payout-runs/:id/lines/:contribution_id", to: "payout_batches#remove_line", as: "remove_line_payout_batch"
    post "money/payout-runs/:id/lines/:contribution_id/refresh", to: "payout_batches#refresh_line", as: "refresh_line_payout_batch"
    post "money/payout-runs/:id/lines/:contribution_id/take-back", to: "payout_batches#take_back_line", as: "take_back_line_payout_batch"

    # Incoming payments: the receivables mirror of Payouts. Money owed TO the org,
    # almost all of it from contracts. Detail route before :production_id so the
    # literal "payment" segment isn't captured as a production id.
    # Bills (money you owe) and invoices to anyone (money owed to you), plan D1 and D2.
    get    "money/bills",              to: "bills#index",   as: "money_bills"
    get    "money/bills/new",          to: "bills#new",     as: "new_money_bill"
    post   "money/bills",              to: "bills#create"
    get    "money/bills/:id",          to: "bills#show",    as: "money_bill"
    get    "money/bills/:id/edit",     to: "bills#edit",    as: "edit_money_bill"
    patch  "money/bills/:id",          to: "bills#update"
    post   "money/bills/:id/pay",      to: "bills#pay",     as: "pay_money_bill"
    post   "money/bills/:id/void",     to: "bills#void",    as: "void_money_bill"
    get    "money/invoices/new",       to: "invoices#new",    as: "new_money_invoice"
    post   "money/invoices",           to: "invoices#create", as: "money_invoices"
    get    "money/invoices/:id",       to: "invoices#show",   as: "money_invoice"
    get    "money/invoices/:id/pdf",   to: "invoices#pdf",    as: "pdf_money_invoice", defaults: { format: "pdf" }
    post   "money/invoices/:id/send",  to: "invoices#send_invoice", as: "send_money_invoice"
    post   "money/invoices/:id/payments", to: "invoices#record_payment", as: "payments_money_invoice"
    post   "money/invoices/:id/void",  to: "invoices#void",   as: "void_money_invoice"
    get  "money/incoming", to: "money_incoming#index", as: "money_incoming"
    get  "money/incoming/received", to: "money_incoming#received", as: "money_incoming_received"
    get  "money/incoming/payment/:id", to: "money_incoming#show", as: "money_incoming_payment"
    post "money/incoming/payment/:id/send_invoice", to: "money_incoming#send_invoice", as: "send_invoice_money_incoming_payment"
    post "money/incoming/payment/:id/mark_received", to: "money_incoming#mark_received", as: "mark_received_money_incoming_payment"
    post "money/incoming/payment/:id/remit", to: "money_incoming#remit", as: "remit_money_incoming_payment"
    get  "money/incoming/:production_id/payments", to: "money_incoming#payments", as: "money_production_incoming_payments"
    get  "money/incoming/:production_id", to: "money_incoming#index", as: "money_production_incoming"

    get "money/payouts", to: "money_payouts#index", as: "money_payouts"
    # Must precede the :production_id routes so "all" isn't eaten as an id.
    get "money/payouts/all", to: "money_payouts#all", as: "money_all_payouts"
    # Slim inline accordion of a production's shows + their payout status (Turbo-frame, lazy).
    get "money/payouts/:production_id/events", to: "money_payouts#events", as: "money_production_payout_events"
    get "money/payouts/:production_id", to: "money_payouts#index", as: "money_production_payouts"
    post "money/payouts/:production_id/send_payment_setup_reminders", to: "money_payouts#send_payment_setup_reminders", as: "send_payment_setup_reminders_money_payouts"

    # Advances - production-level
    get "money/advances", to: "advances#index", as: "money_advances"
    # Slim inline accordion of a production's advances (Turbo-frame, lazy).
    get "money/advances/:production_id/events", to: "advances#events", as: "money_production_advance_events"
    get "money/advances/:production_id", to: "advances#index", as: "money_production_advances"
    get "money/advances/:production_id/new", to: "advances#new", as: "new_money_production_advance"
    post "money/advances/:production_id", to: "advances#create", as: "create_money_production_advance"
    get "money/advances/:production_id/:id", to: "advances#show", as: "money_advance"
    patch "money/advances/:production_id/:id", to: "advances#update"
    delete "money/advances/:production_id/:id", to: "advances#destroy", as: "destroy_money_advance"
    post "money/advances/:production_id/:id/write_off", to: "advances#write_off", as: "write_off_money_advance"
    post "money/advances/:production_id/:id/mark_paid", to: "advances#mark_paid", as: "mark_paid_money_advance"
    delete "money/advances/:production_id/:id/mark_paid", to: "advances#unmark_paid", as: "unmark_paid_money_advance"
    # Advance waivers

    # Show financials - the main financial data view for a show
    get "money/shows/:id/financials", to: "show_financials#show", as: "money_show_financials"
    patch "money/shows/:id/financials", to: "show_financials#update", as: "update_money_show_financials"
    post "money/shows/:id/financials/unmark_non_revenue", to: "show_financials#unmark_non_revenue", as: "unmark_non_revenue_money_show_financials"

    # Expense items - receipt management

    # Payout calculations (PayoutScheme records — "payout calculations" to users).
    # Creating/editing goes through the wizard; the pages here list, show,
    # archive and set which productions use a calculation.
    get "money/calculations", to: "payout_calculations#index", as: "money_payout_calculations"
    get "money/calculations/:id", to: "payout_calculations#show", as: "money_payout_calculation"
    delete "money/calculations/:id", to: "payout_calculations#destroy"
    post "money/calculations/:id/update_defaults", to: "payout_calculations#update_defaults", as: "update_defaults_money_payout_calculation"
    post "money/calculations/:id/archive", to: "payout_calculations#archive", as: "archive_money_payout_calculation"
    post "money/calculations/:id/unarchive", to: "payout_calculations#unarchive", as: "unarchive_money_payout_calculation"

    scope "money/calculations/wizard", as: "money_payout_calculation_wizard", controller: "payout_calculation_wizard" do
      get "start", action: :start
      get "approach", action: :approach
      post "approach", action: :save_approach, as: "save_approach"
      get "amounts", action: :amounts
      post "amounts", action: :save_amounts, as: "save_amounts"
      get "before", action: :before
      post "before", action: :save_before, as: "save_before"
      get "who", action: :who
      post "who", action: :save_who, as: "save_who"
      get "review", action: :review
      post "save", action: :save, as: "save"
      delete "cancel", action: :cancel, as: "cancel"
    end

    # Old "payout scheme" URLs (bookmarks, emails) land on their new homes.
    get "money/schemes", to: redirect("/manage/money/calculations")
    get "money/schemes/new", to: redirect("/manage/money/calculations/wizard/start")
    get "money/schemes/presets", to: redirect("/manage/money/calculations/wizard/start")
    get "money/schemes/:id", to: redirect("/manage/money/calculations/%{id}")
    get "money/schemes/:id/edit", to: redirect("/manage/money/calculations/wizard/start?id=%{id}")

    # Production expenses (amortized costs spread across shows)
    # Nested under /money/financials/:production_id/expenses
    scope "money/financials/:production_id" do
      get  "expenses", to: "production_expenses#index", as: "money_financials_production_expenses"
      get  "expenses/new", to: "production_expenses#new", as: "new_money_financials_production_expense"
      post "expenses", to: "production_expenses#create", as: "create_money_financials_production_expense"
      get  "expenses/:id", to: "production_expenses#show", as: "money_financials_production_expense"
      get  "expenses/:id/edit", to: "production_expenses#edit", as: "edit_money_financials_production_expense"
      patch "expenses/:id", to: "production_expenses#update", as: "update_money_financials_production_expense"
      delete "expenses/:id", to: "production_expenses#destroy", as: "delete_money_financials_production_expense"
      post "expenses/:id/recalculate", to: "production_expenses#recalculate", as: "recalculate_money_financials_production_expense"
      patch "expenses/:id/allocations/:allocation_id/override", to: "production_expenses#override_allocation", as: "override_money_financials_production_expense_allocation"
    end

    # Contractors - manage contractor records
    # Mailing lists (Pro, V1.1; Tim 2026-10-23): followers in lists, segments,
    # and emails to them.
    # Followers shared with this organization through a connected contract,
    # and the dates another organization sells for it: read-only, and free.
    get    "/shared-followers",                               to: "shared_followers#index",         as: "shared_followers"
    get    "/shared-followers/:id/download",                  to: "shared_followers#download",      as: "shared_followers_download"
    patch  "/shared-followers/:id/words",                     to: "shared_followers#update_words",  as: "shared_followers_words"
    patch  "/shared-followers/:id/offer",                     to: "shared_followers#offer",         as: "shared_followers_offer"
    get    "/ticket-sales",                                   to: "sold_elsewhere#index",           as: "sold_elsewhere"
    # "Your ticket page": the public page for dates under contract with
    # other organizations, for an organization with no box office of its own
    # (ContractTicketPage). On any plan.
    get    "/ticket-page",                                    to: "ticket_pages#show",              as: "ticket_page"
    patch  "/ticket-page",                                    to: "ticket_pages#update"
    patch  "/ticket-page/colors",                             to: "ticket_pages#update_colors",     as: "ticket_page_colors"
    patch  "/ticket-page/address",                            to: "ticket_pages#update_address",    as: "ticket_page_address"
    get    "/ticket-page/address/check",                      to: "ticket_pages#check_address",     as: "ticket_page_address_check"
    # The contracts other organizations have written with this one, in its
    # own Contracts section (Tim, 2026-11-30): free, like the two above.
    get    "/contracts-with-you",                             to: "contracts_with_you#index",       as: "contracts_with_you"
    # One of them, on a page of its own (Tim, 2026-12-05).
    get    "/contracts-with-you/:id",                         to: "contracts_with_you#show",        as: "contract_with_you"
    # The courses another organization runs with this one under a contract
    # (CoursesWithYou; Tim, 2026-12-06), and one run of one.
    get    "/courses-with-you",                               to: "courses_with_you#index",         as: "courses_with_you"
    get    "/courses-with-you/:id",                           to: "courses_with_you#show",          as: "course_with_you"
    get    "/contract-income",                                to: "contract_income#index",          as: "contract_income"
    # The first visit to an organization made for a contractor (ContractLanding).
    get    "/welcome",                                        to: "welcome#show",                   as: "welcome"
    # The way into a section's full version, on Pro (OpenSections).
    post   "/sections/:feature/start",                        to: "open_sections#start",            as: "start_section"
    # Newsletters (Tim, 2026-12-06: "Call the section Newsletters, not
    # Mailing Lists"): the section's addresses are under /newsletters from
    # its step 3. The route names keep "mailing_list", as the tables do.
    patch  "/newsletters/:id/words",                        to: "mailing_lists#update_words",      as: "mailing_list_words"
    get    "/newsletters",                                  to: "mailing_lists#index",            as: "mailing_lists"
    post   "/newsletters",                                  to: "mailing_lists#create"
    get    "/newsletters/settings/look/preview",            to: "mailing_list_settings#look_preview", as: "mailing_list_settings_look_preview"
    get    "/newsletters/settings(/:section)",              to: "mailing_list_settings#show",     as: "mailing_list_settings"
    patch  "/newsletters/settings/look",                    to: "mailing_list_settings#update_look", as: "mailing_list_settings_look"
    patch  "/newsletters/settings/checkout",                to: "mailing_list_settings#update_checkout", as: "mailing_list_settings_checkout"
    patch  "/newsletters/settings/contractors/:id",         to: "mailing_list_settings#update_contractor_box", as: "mailing_list_settings_contractor"
    patch  "/newsletters/settings/replies",                 to: "mailing_list_settings#update_replies", as: "mailing_list_settings_replies"
    post   "/newsletters/add-person",                       to: "mailing_lists#add_person",       as: "mailing_lists_add_person"
    # Growing the list (newsletters plan, step 8): the sign-up page, the
    # welcome email, and "Worth an email". Before /newsletters/:id.
    get    "/newsletters/sign-up",                          to: "signup_pages#show",              as: "signup_page"
    get    "/newsletters/sign-up/print",                    to: "signup_pages#print",             as: "signup_page_print"
    get    "/newsletters/welcome",                          to: "welcome_emails#show",            as: "welcome_email"
    patch  "/newsletters/welcome",                          to: "welcome_emails#update"
    patch  "/newsletters/welcome/switch",                   to: "welcome_emails#switch",          as: "welcome_email_switch"
    get    "/newsletters/welcome/preview",                  to: "welcome_emails#preview",         as: "welcome_email_preview"
    post   "/newsletters/welcome/images",                   to: "welcome_emails#image",           as: "welcome_email_images"
    post   "/newsletters/welcome/test",                     to: "welcome_emails#test",            as: "welcome_email_test"
    post   "/newsletters/suggestions/dismiss",              to: "newsletter_suggestions#dismiss", as: "newsletter_suggestion_dismiss"
    # The redesign (Tim, 2026-12-07, "Build them all"): the section's own
    # pages. Home is /newsletters; these are its sub-pages.
    get    "/newsletters/followers",                        to: "followers#index",                as: "newsletter_followers"
    get    "/newsletters/credits",                          to: "email_packs#index",              as: "email_credits"
    get    "/newsletters/templates",                        to: "newsletter_templates#index",     as: "newsletter_templates"
    get    "/newsletters/templates/look",                   to: "newsletter_templates#look",      as: "newsletter_look"
    # Templates and Your look (the redesign's pages 22 to 24). The look saves
    # by itself; a starter is named by its key, an organization's own
    # template by its number. Above /newsletters/templates/:id.
    patch  "/newsletters/templates/look",                   to: "newsletter_templates#update_look"
    get    "/newsletters/templates/look/preview",           to: "newsletter_templates#look_preview", as: "newsletter_look_preview"
    post   "/newsletters/templates",                        to: "newsletter_templates#create"
    post   "/newsletters/templates/starters/:key/use",      to: "newsletter_templates#use_starter",  as: "use_newsletter_starter"
    post   "/newsletters/templates/starters/:key/copy",     to: "newsletter_templates#copy_starter", as: "copy_newsletter_starter"
    get    "/newsletters/templates/:id",                    to: "newsletter_templates#show",      as: "newsletter_template", constraints: { id: /\d+/ }
    patch  "/newsletters/templates/:id",                    to: "newsletter_templates#update",    constraints: { id: /\d+/ }
    delete "/newsletters/templates/:id",                    to: "newsletter_templates#destroy",   constraints: { id: /\d+/ }
    get    "/newsletters/templates/:id/preview",            to: "newsletter_templates#preview",   as: "newsletter_template_preview", constraints: { id: /\d+/ }
    # A template in the builder an email is written in.
    get    "/newsletters/templates/:id/edit",               to: "newsletter_templates#edit",      as: "edit_newsletter_template", constraints: { id: /\d+/ }
    get    "/newsletters/templates/:id/canvas",             to: "newsletter_templates#canvas",    as: "newsletter_template_canvas", constraints: { id: /\d+/ }
    post   "/newsletters/templates/:id/images",             to: "newsletter_templates#image",     as: "newsletter_template_images", constraints: { id: /\d+/ }
    post   "/newsletters/templates/:id/use",                to: "newsletter_templates#use",       as: "use_newsletter_template", constraints: { id: /\d+/ }
    post   "/newsletters/templates/:id/copy",               to: "newsletter_templates#copy",      as: "copy_newsletter_template", constraints: { id: /\d+/ }
    # "Save as a template", for any of the organization's emails.
    post   "/newsletters/emails/:id/template",              to: "newsletter_templates#save_email", as: "follower_email_template"
    # Buying emails (EmailPackPurchase): onto the bill on Pro, by card on
    # the Producer plan.
    post   "/newsletters/buy",                                to: "email_packs#create",             as: "email_packs"
    post   "/newsletters/buy/intent",                         to: "email_packs#intent",             as: "email_pack_intent"
    get    "/newsletters/buy/done",                           to: "email_packs#done",               as: "email_pack_done"
    delete "/newsletters/buy/card",                           to: "email_packs#remove_card",        as: "email_pack_card"
    get    "/newsletters/segments/new",                     to: "segments#new",                   as: "new_segment"
    get    "/newsletters/segments/count",                   to: "segments#count",                 as: "segments_count"
    post   "/newsletters/segments/count",                   to: "segments#count"
    get    "/newsletters/segments/dates",                   to: "segments#dates",                 as: "segments_dates"
    post   "/newsletters/segments/starters",                to: "segments#starters",              as: "segments_starters"
    get    "/newsletters/segments",                         to: "segments#index",                 as: "segments"
    post   "/newsletters/segments",                         to: "segments#create"
    get    "/newsletters/segments/:id/edit",                to: "segments#edit",                  as: "edit_segment"
    post   "/newsletters/segments/:id/duplicate",           to: "segments#duplicate",             as: "duplicate_segment"
    get    "/newsletters/segments/:id",                     to: "segments#show",                  as: "segment"
    patch  "/newsletters/segments/:id",                     to: "segments#update"
    delete "/newsletters/segments/:id",                     to: "segments#destroy"
    # A draft is made by a POST only (Tim, 2026-11-30): the browser fetches a
    # link ahead of a click, so a GET that saved one left "Untitled" drafts
    # nobody had started. The old address goes back to Newsletters.
    get    "/newsletters/emails",                           to: "follower_emails#index",          as: "follower_emails"
    post   "/newsletters/emails",                           to: "follower_emails#create"
    get    "/newsletters/emails/new",                       to: redirect("/manage/newsletters/emails/start")
    get    "/newsletters/emails/start",                     to: "follower_emails#start",          as: "follower_email_start"
    get    "/newsletters/emails/compare",                   to: "follower_emails#compare",        as: "follower_emails_compare"
    get    "/newsletters/emails/:id",                       to: "follower_emails#show",           as: "follower_email"
    get    "/newsletters/emails/:id/edit",                  to: "follower_emails#edit",           as: "edit_follower_email"
    patch  "/newsletters/emails/:id",                       to: "follower_emails#update"
    delete "/newsletters/emails/:id",                       to: "follower_emails#destroy"
    get    "/newsletters/emails/:id/preview",               to: "follower_emails#preview",        as: "follower_email_preview"
    # The editor's own pieces: the email to write on, the preview window,
    # who gets it (saved as it is chosen), a follower to add or leave out,
    # and why one person is or isn't getting it.
    get    "/newsletters/emails/:id/canvas",                to: "follower_emails#canvas",         as: "follower_email_canvas"
    get    "/newsletters/emails/:id/preview-window",        to: "follower_emails#preview_window", as: "follower_email_preview_window"
    patch  "/newsletters/emails/:id/audience",              to: "follower_emails#audience",       as: "follower_email_audience"
    get    "/newsletters/emails/:id/people",                to: "follower_emails#people",         as: "follower_email_people"
    get    "/newsletters/emails/:id/why",                   to: "follower_emails#why",            as: "follower_email_why"
    post   "/newsletters/emails/:id/test",                  to: "follower_emails#test",           as: "follower_email_test"
    post   "/newsletters/emails/:id/deliver",               to: "follower_emails#deliver",        as: "follower_email_deliver"
    post   "/newsletters/emails/:id/take-back",             to: "follower_emails#take_back",      as: "follower_email_take_back"
    post   "/newsletters/emails/:id/images",                to: "follower_emails#image",          as: "follower_email_images"
    get    "/newsletters/emails/:id/check",                 to: "follower_emails#check",          as: "follower_email_check"
    delete "/newsletters/emails/:id/blocks/:block_id",      to: "follower_emails#take_out",       as: "follower_email_take_out"
    post   "/newsletters/emails/:id/unschedule",            to: "follower_emails#unschedule",     as: "follower_email_unschedule"
    post   "/newsletters/emails/:id/resend",                to: "follower_emails#resend",         as: "follower_email_resend"
    get    "/newsletters/emails/:id/recipients",            to: "follower_emails#recipients",     as: "follower_email_recipients"
    # One follower's own page: every email they got, and what they did.
    get    "/newsletters/growth",                           to: "followers#growth",               as: "follower_growth"
    get    "/newsletters/followers/:id",                    to: "followers#show",                 as: "follower"
    get    "/newsletters/:id",                              to: "mailing_lists#show",             as: "mailing_list"
    patch  "/newsletters/:id",                              to: "mailing_lists#update"
    patch  "/newsletters/:id/productions",                  to: "mailing_lists#update_productions", as: "mailing_list_productions"
    post   "/newsletters/:id/archive",                      to: "mailing_lists#archive",          as: "archive_mailing_list"
    post   "/newsletters/:id/unarchive",                    to: "mailing_lists#unarchive",        as: "unarchive_mailing_list"
    post   "/newsletters/:id/export",                       to: "mailing_lists#export",           as: "export_mailing_list"
    post   "/newsletters/:id/followers/check",              to: "list_followers#check",           as: "check_mailing_list_followers"
    post   "/newsletters/:id/followers",                    to: "list_followers#create",          as: "mailing_list_followers"
    delete "/newsletters/:id/followers/:follower_id",       to: "list_followers#destroy",         as: "mailing_list_follower"
    # A spreadsheet of followers (FollowerUpload): the file, then its columns and the check (both on the GET), and the adding.
    get    "/newsletters/:id/upload",                       to: "follower_uploads#new",           as: "mailing_list_upload"
    post   "/newsletters/:id/upload",                       to: "follower_uploads#create"
    post   "/newsletters/:id/upload/add",                   to: "follower_uploads#add",           as: "mailing_list_upload_add"
    # The section's addresses before step 3: a saved link or an old
    # notification still opens the same page.
    get    "/mailing-lists(/*rest)",                          to: redirect { |params, request|
      path = "/manage/newsletters#{"/#{params[:rest]}" if params[:rest].present?}"
      request.query_string.present? ? "#{path}?#{request.query_string}" : path
    }

    resources :contractors, path: "money/contractors" do
      member do
        post :invite
        # The add-a-person modal: preview what a person will be sent, then link
        # + send in one confirmed step.
        get  :preview_person
        post :add_person
      end
    end

    # Contracts - third-party productions and venue rentals
    # Contract settings — org-level services catalog (top of the Contracts section).
    # Declared before resources :contracts so "settings" isn't captured as an :id.
    get    "contracts/settings",              to: "contract_settings#show",           as: "contract_settings"
    patch  "contracts/settings/payment-methods", to: "contract_settings#update_payment_methods",
                                                 as: "contract_settings_payment_methods"
    patch  "contracts/settings/notifications", to: "contract_settings#update_notifications",
                                               as: "contract_settings_notifications"
    patch  "contracts/settings/signing",      to: "contract_settings#update_signing",
                                              as: "contract_settings_signing"
    patch  "contracts/settings/invoices",     to: "contract_settings#update_invoices",
                                              as: "contract_settings_invoices"
    # Which of the organization's services contracts offer, and their terms.
    patch  "contracts/settings/services",     to: "contract_settings#update_services", as: "contract_settings_services"
    # Whether a contract that includes CocoScout Ticketing must carry its tickets.
    patch  "contracts/settings/ticketing",    to: "contract_settings#update_ticketing", as: "contract_settings_ticketing"
    # Contract-document templates. The list is the "Templates" tab of Contract
    # Settings (contract_settings#show); this owns the form pages + mutations.
    # Pathed under "contracts/templates" so it never collides with a contract :id.
    resources :contract_templates, path: "contracts/templates",
              only: %i[new create edit update destroy]
    # Sections are named, never positional — declared last so the specific
    # routes above win.
    get "contracts/settings/:section",     to: "contract_settings#show",           as: "contract_settings_section"

    resources :contracts, path: "contracts", except: %i[new edit] do
      collection do
        # All and Past were folded into the Contracts page; they redirect there.
        get :all
        get :completed
        get :reports
      end
      member do
        post :reopen
        get :cancel
        post :process_cancel
        # Amend contract flow with nested paths
        get "amend", action: :amend_choose, as: :amend_choose
        # The production's name and description: what it's called and how its
        # ticket page describes it. No dates, no money, no new paper.
        get "amend/basics", action: :amend_basics, as: :amend_basics
        post "amend/basics", action: :apply_amend_basics, as: :apply_amend_basics
        get "amend/people", action: :amend_people, as: :amend_people
        post "amend/people", action: :add_amend_person, as: :add_amend_person
        delete "amend/people", action: :remove_amend_person, as: :remove_amend_person
        # Changing dates is its own job — no financial regeneration at all.
        # The form GETs review (a preview, no side effects — and a POST that
        # renders 200 HTML would be ignored by Turbo); confirming posts the
        # same params to apply.
        # The organization's "no" to a contractor's request about a date.
        post "date_requests/:request_id/keep", action: :keep_date_request, as: :keep_date_request
        # The contractor's request to connect the contract to their own
        # organization: accept and decline, for a request made before contracts connected by
        # themselves (ContractConnections).
        post "connection/accept", action: :accept_connection, as: :accept_connection
        post "connection/decline", action: :decline_connection, as: :decline_connection
        patch "connection/images", action: :update_connection_images, as: :connection_images
        get "amend/dates", action: :amend_dates, as: :amend_dates
        get "amend/dates/review", action: :review_amend_dates, as: :review_amend_dates
        post "amend/dates", action: :apply_amend_dates, as: :apply_amend_dates
        # What removed dates left to do (tickets, staff) sits on the contract
        # page until it's done or dismissed.
        delete "amend/dates/follow_up", action: :dismiss_date_removal_follow_up, as: :dismiss_date_removal_follow_up
        # Changing the room is smaller still — same nights, same deal, just a
        # different space at the same venue. No repapering.
        get "amend/space", action: :amend_space, as: :amend_space
        post "amend/space", action: :apply_amend_space, as: :apply_amend_space
        # Which services each date gets and what they cost, on dates not
        # settled yet. The deal stays as it is. Staged by POST, then a review.
        get "amend/services", action: :amend_services, as: :amend_services
        post "amend/services", action: :stage_amend_services, as: :stage_amend_services
        get "amend/services/review", action: :review_amend_services, as: :review_amend_services
        post "amend/services/apply", action: :apply_amend_services, as: :apply_amend_services
        get "amend/bookings", action: :amend_bookings, as: :amend_bookings
        post "amend/bookings", action: :save_amend_bookings, as: :save_amend_bookings
        get "amend/events", action: :amend_events, as: :amend_events
        get "amend/tickets", action: :amend_tickets, as: :amend_tickets
        post "amend/tickets", action: :save_amend_tickets, as: :save_amend_tickets
        get "amend/payments", action: :amend_payments, as: :amend_payments
        post "amend/payments", action: :save_amend_payments, as: :save_amend_payments
        # Financials' second screen: every date with its terms (Review the dates).
        get "amend/review_dates", action: :amend_review_dates, as: :amend_review_dates
        patch "amend/review_dates", action: :save_amend_review_dates
        post "amend/review_dates", action: :finish_amend_review_dates
        get "amend/ticketing_tech", action: :amend_ticketing_tech, as: :amend_ticketing_tech
        post "amend/ticketing_tech", action: :save_amend_ticketing_tech, as: :save_amend_ticketing_tech
        get "amend/review", action: :amend_review, as: :amend_review
        post "amend/apply", action: :apply_amendments, as: :apply_amendments
      end
      # Appendixes: titled rich-text sections at the end of the contract body,
      # managed from the Prepare step.
      resources :contract_appendixes, only: %i[create update destroy], path: "appendixes"
      resources :contract_documents, only: %i[create destroy], path: "documents"
      resources :contract_payments, only: %i[update destroy], path: "payments" do
        member do
          post :mark_paid
          post :pay_offline
          post :add_to_payout_run
          delete :remove_from_payout_run
          post :refresh_in_payout_run
          post :combine
          post :split
          patch :settlement
          patch :change_amount
        end
      end
      # Native e-signature: revoke an outstanding request. (Sending happens in the
      # wizard's Prepare → Sign → Send steps.)
      resource :signature, only: %i[destroy], controller: "contract_signatures"
    end

    # Contract wizard
    get  "contracts/wizard/new", to: "contract_wizard#new", as: "new_contract_wizard"
    post "contracts/wizard/create_draft", to: "contract_wizard#create_draft", as: "create_draft_contract_wizard"
    get  "contracts/:contract_id/wizard/resume", to: "contract_wizard#resume", as: "resume_contract_wizard"
    get  "contracts/:contract_id/wizard/production", to: "contract_wizard#production", as: "production_contract_wizard"
    post "contracts/:contract_id/wizard/production", to: "contract_wizard#save_production"
    get  "contracts/:contract_id/wizard/signing", to: "contract_wizard#signing", as: "signing_contract_wizard"
    post "contracts/:contract_id/wizard/signing", to: "contract_wizard#save_signing"
    get  "contracts/:contract_id/wizard/people", to: "contract_wizard#people", as: "people_contract_wizard"
    post "contracts/:contract_id/wizard/people", to: "contract_wizard#save_people"
    post "contracts/:contract_id/wizard/people/members", to: "contract_wizard#add_person", as: "people_members_contract_wizard"
    delete "contracts/:contract_id/wizard/people/members", to: "contract_wizard#remove_person"
    get  "contracts/:contract_id/wizard/contractor", to: "contract_wizard#contractor", as: "contractor_contract_wizard"
    post "contracts/:contract_id/wizard/contractor", to: "contract_wizard#save_contractor"
    get  "contracts/:contract_id/wizard/bookings", to: "contract_wizard#bookings", as: "bookings_contract_wizard"
    post "contracts/:contract_id/wizard/bookings", to: "contract_wizard#save_bookings"
    # The old "Review your schedule" step: now just lands on Financials.
    get  "contracts/:contract_id/wizard/schedule_preview", to: "contract_wizard#schedule_preview", as: "schedule_preview_contract_wizard"
    # Financials' second screen: every date and its terms.
    get   "contracts/:contract_id/wizard/review_dates", to: "contract_wizard#review_dates", as: "review_dates_contract_wizard"
    patch "contracts/:contract_id/wizard/review_dates", to: "contract_wizard#save_review_dates"
    post  "contracts/:contract_id/wizard/review_dates", to: "contract_wizard#finish_review_dates"
    get  "contracts/:contract_id/wizard/tickets", to: "contract_wizard#tickets", as: "tickets_contract_wizard"
    post "contracts/:contract_id/wizard/tickets", to: "contract_wizard#save_tickets"
    # The old Ticketing step's address: lands on Tickets.
    get  "contracts/:contract_id/wizard/ticketing", to: "contract_wizard#ticketing", as: "ticketing_contract_wizard"
    post "contracts/:contract_id/wizard/ticketing", to: "contract_wizard#save_ticketing"
    get  "contracts/:contract_id/wizard/tech", to: "contract_wizard#tech", as: "tech_contract_wizard"
    post "contracts/:contract_id/wizard/tech", to: "contract_wizard#save_tech"
    get  "contracts/:contract_id/wizard/payments", to: "contract_wizard#payments", as: "payments_contract_wizard"
    post "contracts/:contract_id/wizard/payments", to: "contract_wizard#save_payments"
    get  "contracts/:contract_id/wizard/documents", to: "contract_wizard#documents", as: "documents_contract_wizard"
    post "contracts/:contract_id/wizard/documents", to: "contract_wizard#save_documents"
    delete "contracts/:contract_id/wizard/documents/:document_id", to: "contract_wizard#delete_document", as: "delete_document_contract_wizard"
    get  "contracts/:contract_id/wizard/review", to: "contract_wizard#review", as: "review_contract_wizard"
    post "contracts/:contract_id/wizard/review", to: "contract_wizard#save_review", as: "save_review_contract_wizard"
    post "contracts/:contract_id/wizard/activate", to: "contract_wizard#activate", as: "activate_contract_wizard"
    # E-sign document flow (after the data review): prepare → sign → send.
    get  "contracts/:contract_id/wizard/prepare", to: "contract_wizard#prepare", as: "prepare_contract_wizard"
    post "contracts/:contract_id/wizard/prepare", to: "contract_wizard#save_prepare"
    get  "contracts/:contract_id/wizard/sign", to: "contract_wizard#sign", as: "sign_contract_wizard"
    post "contracts/:contract_id/wizard/sign", to: "contract_wizard#save_sign"
    get  "contracts/:contract_id/wizard/send", to: "contract_wizard#send_step", as: "send_contract_wizard"
    post "contracts/:contract_id/wizard/send", to: "contract_wizard#save_send"
    post "contracts/:contract_id/wizard/link_signer", to: "contract_wizard#link_signer", as: "link_signer_contract_wizard"
    post "contracts/:contract_id/wizard/unsign", to: "contract_wizard#unsign", as: "unsign_contract_wizard"
    delete "contracts/:contract_id/wizard/cancel", to: "contract_wizard#cancel", as: "cancel_contract_wizard"

    # Accessibility for a location and for a room (accessibility plan §1).
    get   "locations/:location_id/accessibility",                  to: "access_profiles#edit",   as: "location_access"
    patch "locations/:location_id/accessibility",                  to: "access_profiles#update"
    get   "locations/:location_id/spaces/:space_id/accessibility", to: "access_profiles#edit",   as: "location_space_access"
    patch "locations/:location_id/spaces/:space_id/accessibility", to: "access_profiles#update"

    # Location spaces
    scope "locations/:location_id" do
      resources :location_spaces, path: "spaces", only: %i[index show create update destroy] do
        member do
          post :set_default
        end
      end
    end

    # Show payouts - now under /money/shows/:id/payouts
    get "money/shows/:id/payouts", to: "show_payouts#show", as: "money_show_payout"
    patch "money/shows/:id/payouts", to: "show_payouts#update"
    put "money/shows/:id/payouts", to: "show_payouts#update"
    post "money/shows/:id/payouts/calculate", to: "show_payouts#calculate", as: "calculate_money_show_payout"
    post "money/shows/:id/payouts/add_to_run", to: "show_payouts#add_to_payout_run", as: "add_to_run_money_show_payout"
    post "money/shows/:id/payouts/promote_guest", to: "show_payouts#promote_guest", as: "promote_guest_money_show_payout"
    # Tonight's calculation: customize the amounts (override), pick a different
    # calculation for this show (and optionally its future shows), or go back
    # to the production's own.
    patch "money/shows/:id/payouts/save_override", to: "show_payouts#save_override", as: "save_override_money_show_payout"
    delete "money/shows/:id/payouts/clear_override", to: "show_payouts#clear_override", as: "clear_override_money_show_payout"
    patch "money/shows/:id/payouts/apply_choice", to: "show_payouts#apply_choice", as: "apply_choice_money_show_payout"
    patch "money/shows/:id/payouts/use_default", to: "show_payouts#use_default", as: "use_default_money_show_payout"
    post "money/shows/:id/payouts/line_items/:line_item_id/mark_paid", to: "show_payouts#mark_line_item_paid", as: "mark_line_item_paid_money_show_payout"
    delete "money/shows/:id/payouts/line_items/:line_item_id/mark_paid", to: "show_payouts#unmark_line_item_paid", as: "unmark_line_item_paid_money_show_payout"
    delete "money/shows/:id/payouts/line_items/:line_item_id/remove_from_run", to: "show_payouts#remove_from_run", as: "remove_line_item_from_run_money_show_payout"
    post "money/shows/:id/payouts/line_items/:line_item_id/removed", to: "show_payouts#remove_payout", as: "remove_payout_money_show_payout"
    delete "money/shows/:id/payouts/line_items/:line_item_id/removed", to: "show_payouts#restore_payout", as: "restore_payout_money_show_payout"
    post "money/shows/:id/payouts/mark_all_offline", to: "show_payouts#mark_all_offline", as: "mark_all_offline_money_show_payout"
    post "money/shows/:id/payouts/send_payment_reminders", to: "show_payouts#send_payment_reminders", as: "send_payment_reminders_money_show_payout"
    post "money/shows/:id/payouts/close_as_non_paying", to: "show_payouts#close_as_non_paying", as: "close_as_non_paying_money_show_payout"
    post "money/shows/:id/payouts/reopen", to: "show_payouts#reopen", as: "reopen_money_show_payout"
    post "money/shows/:id/payouts/add_line_item", to: "show_payouts#add_line_item", as: "add_line_item_money_show_payout"
    delete "money/shows/:id/payouts/line_items/:line_item_id", to: "show_payouts#remove_line_item", as: "remove_line_item_money_show_payout"
    post "money/shows/:id/payouts/add_missing_cast", to: "show_payouts#add_missing_cast", as: "add_missing_cast_money_show_payout"
    # Show advances - issue advances to cast members for a show
    post "money/shows/:id/payouts/issue_advances", to: "show_payouts#issue_advances", as: "issue_advances_money_show_payout"
    # Reset calculation - clear calculated state and line items
    delete "money/shows/:id/payouts/reset_calculation", to: "show_payouts#reset_calculation", as: "reset_calculation_money_show_payout"

    # Course Offerings (top-level)
    # Course settings — declared before the courses/:id routes below so
    # "settings" is never captured as a course id.
    get    "courses/settings",                 to: "course_settings#show",           as: "course_settings"
    post   "courses/settings/connect",         to: "course_settings#connect",        as: "course_settings_connect"
    get    "courses/settings/return",          to: "course_settings#connect_return", as: "course_settings_return"
    get    "courses/settings/refresh",         to: "course_settings#connect_refresh", as: "course_settings_refresh"
    # Named sections, declared last so the specific routes above win.
    patch  "courses/settings/tax",             to: "course_settings#update_tax",     as: "course_settings_tax"
    patch  "courses/settings/fees",            to: "course_settings#update_fees",    as: "course_settings_fees"
    patch  "courses/settings/pricing",         to: "course_settings#update_pricing", as: "course_settings_pricing"
    patch  "courses/settings/pay_over_time",   to: "course_settings#update_pay_over_time", as: "course_settings_pay_over_time"
    patch  "courses/settings/seats",           to: "course_settings#update_seats",   as: "course_settings_seats"
    patch  "courses/settings/approval",        to: "course_settings#update_approval", as: "course_settings_approval"
    patch  "courses/settings/reminders",       to: "course_settings#update_reminders", as: "course_settings_reminders"
    patch  "courses/settings/instructor_pay",  to: "course_settings#update_instructor_pay", as: "course_settings_instructor_pay"
    get    "courses/settings/:section",        to: "course_settings#show",           as: "course_settings_section"
    # Stripe has live onboarding links pointing at the old return/refresh URLs.
    get    "courses/payouts/settings",         to: redirect("/manage/courses/settings")
    get    "courses/payouts/settings/return",  to: "course_settings#connect_return"
    get    "courses/payouts/settings/refresh", to: "course_settings#connect_refresh"

    # A run's waitlist and a course's next run list (CourseWaitlist).
    post   "courses/waitlist/:token/offer", to: "course_waitlists#offer",        as: "course_waitlist_offer"
    delete "courses/waitlist/:token",       to: "course_waitlists#destroy",      as: "course_waitlist_entry"
    post   "courses/:id/waitlist/open",     to: "course_waitlists#open_to_list", as: "course_offering_open_to_list"
    post   "courses/:id/waitlist/move",     to: "course_waitlists#move",         as: "course_offering_move_waitlist"
    patch  "courses/settings/waitlists",    to: "course_settings#update_waitlists", as: "course_settings_waitlists"

    # Courses' own sales reports, on every plan (Reports lists them on Pro).
    get "courses/sales/by-date",   to: "course_reports#by_date",   as: "course_sales_by_date"
    get "courses/sales/by-course", to: "course_reports#by_course", as: "course_sales_by_course"
    get "courses/sales/course/:production_id", to: "course_reports#course", as: "course_sales_course"

    # A course's own prices and spots (CourseSetup), and prices by period
    # for a course or one run (CoursePricePeriod).
    get    "courses/course/:production_id(/:section)", to: "course_setups#show", as: "course_setup",
           constraints: { section: /price|periods|seats|instructors|approval|fees|payouts|waitlist|next_run_list|runs/ }
    # A course that approves each registration (CourseApproval).
    post   "courses/registrations/:id/approve", to: "course_approvals#approve", as: "course_registration_approve"
    post   "courses/registrations/:id/decline", to: "course_approvals#decline", as: "course_registration_decline"
    # Instructors by level (CourseInstructors): the course's, and one date's own.
    post   "courses/course/:production_id/instructors",            to: "course_instructors#create",  as: "course_instructors"
    patch  "courses/course/:production_id/instructors/:person_id", to: "course_instructors#update",  as: "course_instructor"
    delete "courses/course/:production_id/instructors/:person_id", to: "course_instructors#destroy"
    patch  "courses/dates/:show_id",                        to: "course_sessions#update",      as: "course_session"
    get    "courses/dates/:show_id/instructors",            to: "session_instructors#show",    as: "session_instructors"
    post   "courses/dates/:show_id/instructors",            to: "session_instructors#create"
    patch  "courses/dates/:show_id/instructors/:person_id", to: "session_instructors#update",  as: "session_instructor"
    delete "courses/dates/:show_id/instructors/:person_id", to: "session_instructors#destroy"
    delete "courses/dates/:show_id/instructors",            to: "session_instructors#clear"
    patch  "courses/course/:production_id", to: "course_setups#update"
    post   "courses/prices",                to: "course_price_periods#create",  as: "course_price_periods"
    patch  "courses/prices/:id",            to: "course_price_periods#update",  as: "course_price_period"
    delete "courses/prices/:id",            to: "course_price_periods#destroy"

    get "courses",              to: "course_offerings#index",   as: "course_offerings"

    # The window that starts a course or another run of one (before the
    # :id routes, so "new" isn't taken for a run). The six-step set-up it
    # replaced lived under courses/wizard; anything still pointing there
    # lands on the window.
    get  "courses/new",           to: "course_starts#new",    as: "new_course_run"
    post "courses/new",           to: "course_starts#create", as: "create_course_run"
    get  "courses/wizard(/*rest)", to: redirect("/manage/courses/new")

    # Promo code validation (must be before :id routes)

    # Course Offering CRUD (after wizard so :id doesn't match "wizard")
    get "courses/:id",          to: "course_offerings#show",    as: "course_offering"
    get "courses/:id/edit",     to: "course_offerings#edit",    as: "edit_course_offering"
    patch "courses/:id",        to: "course_offerings#update"
    put "courses/:id",          to: "course_offerings#update"
    delete "courses/:id",       to: "course_offerings#destroy",   as: "delete_course_offering"
    post "courses/:id/open",     to: "course_offerings#open_registration",  as: "open_course_offering"
    post "courses/:id/close",    to: "course_offerings#close_registration", as: "close_course_offering"
    patch "courses/:id/boxes/:list_id", to: "course_offerings#offer_box", as: "course_offering_box"
    post "courses/:id/complete", to: "course_offerings#mark_completed",      as: "complete_course_offering"
    post "courses/:id/reopen",   to: "course_offerings#reopen",             as: "reopen_course_offering"
    post "courses/:id/archive",  to: "course_offerings#archive",            as: "archive_course_offering"
    post "courses/:id/unarchive", to: "course_offerings#unarchive",         as: "unarchive_course_offering"
    post "courses/:id/cancel",    to: "course_offerings#cancel_course",     as: "cancel_course_offering"
    post "courses/:id/retry_cancellation", to: "course_offerings#retry_cancellation", as: "retry_cancellation_course_offering"
    post "courses/:id/add_sessions", to: "course_offerings#add_sessions", as: "course_offering_add_sessions"
    get  "courses/:id/search_instructor",  to: "course_offerings#search_instructor",  as: "course_offering_search_instructor"
    post "courses/:id/update_instructor",  to: "course_offerings#update_instructor",  as: "course_offering_update_instructor"
    post "courses/:id/invite_instructor",  to: "course_offerings#invite_instructor",  as: "course_offering_invite_instructor"
    post "courses/:id/registrations/:registration_id/cancel", to: "course_offerings#cancel_registration", as: "course_offering_cancel_registration"
    post "courses/:id/registrations/:registration_id/resend", to: "course_offerings#resend_confirmation", as: "course_offering_resend_confirmation"
    # Paying for a course over time (CoursePaymentPlans): a run's own ways, and what the team chooses about a student's payments.
    patch "courses/:id/pay_over_time", to: "course_payment_plans#ways", as: "course_offering_pay_over_time"
    post "courses/:id/registrations/:registration_id/payments/retry", to: "course_payment_plans#retry", as: "course_offering_retry_payment"
    post "courses/:id/registrations/:registration_id/payments/stop", to: "course_payment_plans#stop", as: "course_offering_stop_payments"
    get  "courses/:id/students/new", to: "course_offerings#new_student",    as: "new_course_offering_student"
    # A run's page: its sections down the left (the courses refresh).
    get  "courses/:id/approve",  to: "course_offerings#approvals",     as: "course_offering_approvals"
    get  "courses/:id/waitlist", to: "course_offerings#waitlist",      as: "course_offering_waitlist"
    get  "courses/:id/sessions", to: "course_offerings#sessions",      as: "course_offering_sessions"
    post "courses/:id/registrations/:registration_id/move", to: "course_offerings#move_registration", as: "course_offering_move_registration"
    get   "courses/:id/roster",      to: "course_offerings#roster",         as: "course_offering_roster"
    get   "courses/:id/attendance",  to: "course_offerings#attendance",     as: "course_offering_attendance"
    patch "courses/:id/attendance",  to: "course_offerings#save_attendance"
    post "courses/:id/students",     to: "course_offerings#create_student", as: "course_offering_students"
    # A session moved after students registered: tell them.
    get  "courses/:id/change",      to: "course_offerings#change_review",    as: "course_offering_change"
    post "courses/:id/change",      to: "course_offerings#tell_change"
    post "courses/:id/change/told", to: "course_offerings#mark_change_told", as: "course_offering_change_told"
    post "courses/:id/registrations/:registration_id/refund", to: "course_offerings#refund_registration", as: "course_offering_refund_registration"
    post "courses/:id/enable_questionnaire",  to: "course_offerings#enable_questionnaire",  as: "course_offering_enable_questionnaire"
    post "courses/:id/disable_questionnaire", to: "course_offerings#disable_questionnaire", as: "course_offering_disable_questionnaire"
    post "courses/:id/send_questionnaire",    to: "course_offerings#send_questionnaire",    as: "course_offering_send_questionnaire"
    get  "courses/:id/questionnaire",         to: "course_offerings#questionnaire",         as: "course_offering_questionnaire"
    patch "courses/:id/questionnaire",        to: "course_offerings#update_questionnaire_settings", as: "update_course_offering_questionnaire"

    # Course offering payouts
    # Course payout settings — how the ORG gets paid its course revenue. Lives in
    # Courses (not the Pro-only Money section) since courses are free.
    get    "courses/:course_offering_id/money", to: "course_money#show",                    as: "course_money"
    get    "courses/:course_offering_id/money/payments", to: "course_money#payments",        as: "course_money_payments"
    post   "courses/:course_offering_id/money/pay",      to: "course_money#pay",             as: "course_money_pay"
    post   "courses/:course_offering_id/money/run",      to: "course_money#add_to_run",      as: "course_money_add_to_run"
    post   "courses/:course_offering_id/money/instructors/:person_id", to: "course_money#change_pay", as: "course_money_change_pay"
    post   "courses/:course_offering_id/money/lines/:line_item_id/paid", to: "course_money#mark_paid", as: "course_money_mark_paid"
    get    "courses/payouts/run",              to: "course_payout_runs#show",               as: "course_payout_run"
    post   "courses/payouts/run/pay",          to: "course_payout_runs#pay",                as: "course_payout_run_pay"

    get  "courses/:course_offering_id/payout",                  to: "course_offering_payouts#show",                    as: "course_offering_payout"
    post "courses/:course_offering_id/payout/calculate",        to: "course_offering_payouts#calculate",               as: "course_offering_payout_calculate"
    post "courses/:course_offering_id/payout/recalculate",      to: "course_offering_payouts#recalculate",             as: "course_offering_payout_recalculate"
    patch "courses/:course_offering_id/payout/revenue_override", to: "course_offering_payouts#update_revenue_override", as: "course_offering_payout_revenue_override"
    post "courses/:course_offering_id/payout/add_to_run",       to: "course_offering_payouts#add_to_run",              as: "course_offering_payout_add_to_run"
    post "courses/:course_offering_id/payout/line_items/:line_item_id/mark_paid", to: "course_offering_payouts#mark_line_item_paid", as: "course_offering_payout_mark_line_item_paid"

    # Note: auditions routes are now under signups/auditions
  end

  # Junkers
  get "/wp-admin/*", to: proc { [ 200, {}, [ "" ] ] }
  get "/wp-include/*", to: proc { [ 200, {}, [ "" ] ] }
  get "/.well-known/appspecific/*path", to: proc { [ 204, {}, [] ] }
  # Which links open in the iOS app (universal links).
  get "/.well-known/apple-app-site-association", to: "apple_app_site_associations#show", format: false,
                                                 defaults: { format: :json }
  # ...and in the Android app (App Links).
  get "/.well-known/assetlinks.json", to: "android_asset_links#show", format: false, defaults: { format: :json }

  # Vacancy flow (cast member can't make it to a show)
  scope "/vacancy/:show_id" do
    get "/",        to: "vacancy#show",    as: "vacancy"
    post "/confirm", to: "vacancy#confirm", as: "vacancy_confirm"
    get "/success",  to: "vacancy#success", as: "vacancy_success"
  end

  # Claim a shift someone can't make (the staff cover invitation's link; no login)
  scope "/claim-shift/:token" do
    get "/",         to: "claim_shift#show",    as: "claim_shift"
    post "/claim",   to: "claim_shift#claim",   as: "do_claim_shift"
    post "/decline", to: "claim_shift#decline", as: "decline_claim_shift"
    get "/success",  to: "claim_shift#success", as: "claim_shift_success"
  end

  # Claim vacancy flow (invited person claims a role)
  scope "/claim/:token" do
    get "/",        to: "claim_vacancy#show",    as: "claim_vacancy"
    post "/claim",  to: "claim_vacancy#claim",   as: "do_claim_vacancy"
    post "/decline", to: "claim_vacancy#decline", as: "decline_claim_vacancy"
    get "/success", to: "claim_vacancy#success", as: "claim_vacancy_success"
  end

  # Profile routes (top-level) - supports optional :person_id for multi-profile editing
  get    "/profile",         to: "profile#index",   as: "profile"
  # A section of the profile, each at its own address (ProfileEditorHelper::SECTIONS).
  get    "/profile/:section", to: "profile#index", as: "profile_section",
         constraints: { section: /about|headshots|links|shows|videos|credits|training|skills|resumes|post/ }
  patch  "/profile", to: "profile#update"  # Fallback for requests without ID (uses default profile)
  patch  "/profile/visibility", to: "profile#update_visibility", as: "update_profile_visibility"
  # One date on or off the public profile (ProfileHiddenDate).
  patch  "/profile/shows/:show_id/visibility", to: "profile#update_date_visibility", as: "update_profile_date_visibility", constraints: { show_id: /\d+/ }
  # Shows elsewhere that they add themselves (OutsideShow).
  post   "/profile/shows/added", to: "profile#add_show", as: "add_profile_show"
  patch  "/profile/shows/added/:outside_show_id", to: "profile#change_show", as: "added_profile_show", constraints: { outside_show_id: /\d+/ }
  delete "/profile/shows/added/:outside_show_id", to: "profile#remove_show", constraints: { outside_show_id: /\d+/ }
  patch  "/profile/shows/added/:outside_show_id/visibility", to: "profile#update_added_show_visibility", as: "update_added_profile_show_visibility", constraints: { outside_show_id: /\d+/ }
  post   "/profile/video_details", to: "profile#video_details", as: "profile_video_details"
  patch  "/profile/headshots/:id/set_primary", to: "profile#set_primary_headshot", as: "set_primary_headshot"

  # Which part of a headshot is shown (HeadshotFrame).
  patch  "/profile/headshots/:id/frame", to: "profile#frame_headshot", as: "frame_headshot"

  # Profile routes with ID (for editing specific profiles)
  get    "/profile/:id", to: "profile#show", as: "edit_profile", constraints: { id: /\d+/ }
  get    "/profile/:id/:section", to: "profile#show", as: "edit_profile_section",
         constraints: { id: /\d+/, section: /about|headshots|links|shows|videos|credits|training|skills|resumes|post/ }
  patch  "/profile/:id", to: "profile#update", as: "update_profile", constraints: { id: /\d+/ }
  post   "/profile/:id/check-url-availability", to: "profile#check_url_availability", as: "check_url_availability_profile", constraints: { id: /\d+/ }
  patch  "/profile/:id/update-url", to: "profile#update_url", as: "update_url_profile", constraints: { id: /\d+/ }
  # The shows they were in on CocoScout, added to their credits as confirmed.
  post   "/profile/:id/show-credits", to: "profile#add_show_credits", as: "show_credits_profile", constraints: { id: /\d+/ }
  get    "/profile/:id/change-email", to: "profile#change_email", as: "change_email_profile", constraints: { id: /\d+/ }
  patch  "/profile/:id/change-email", to: "profile#update_email", as: "update_email_profile", constraints: { id: /\d+/ }

  # Public profiles (must be last to catch any remaining paths)
  # The résumé a performer's profile makes, as a PDF.
  get "/:public_key/resume", to: "public_profiles#resume", as: "public_profile_resume",
                             constraints: { public_key: /[a-z0-9][a-z0-9-]{2,29}/ }
  # What the Contact button on a performer's public profile sends.
  post "/:public_key/contact", to: "profile_inquiries#create", as: "profile_inquiries",
                               constraints: { public_key: /[a-z0-9][a-z0-9-]{2,29}/ }
  get "/:public_key/:show_id", to: "public_profiles#production_show", as: "public_profile_show",
                               constraints: { public_key: /[a-z0-9][a-z0-9-]{2,29}/, show_id: /\d+/ }
  get "/:public_key", to: "public_profiles#show", as: "public_profile",
                      constraints: { public_key: /[a-z0-9][a-z0-9-]{2,29}/ }
end
