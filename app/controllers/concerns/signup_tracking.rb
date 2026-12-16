# frozen_string_literal: true

# Carries a visitor's signup intent from the public marketing pages to the
# moment that needs it, several requests later:
#
#   session[:signup_intent] — WHY they're signing up ("producer",
#   "performer", or "page": they pressed "Make yours" on a performer's public
#   page, and session[:signup_from_page] holds whose), set by the CTA they
#   clicked. Last touch wins — someone who
#   browses the performer page and then clicks "Start free" under the Producer
#   tier means producer. Consumed once by the post-signup landing to decide
#   which side of the app greets them. "Go Pro" CTAs additionally carry
#   session[:signup_plan] / session[:signup_plan_interval] so the plan choice
#   survives to the producer setup flow.
#
# The value rides in the session rather than the query string because signup
# happens long after the link is clicked, and because a session value can't be
# forged by posting a crafted form. Only allowlisted slugs are accepted.
#
# Deliberately included only in the public-facing controllers (HomeController,
# AuthController) rather than ApplicationController: Manage::ManageController
# descends straight from ActionController::Base, so an ApplicationController
# filter wouldn't reach /manage anyway. Capture happens out here; everything
# else only ever reads the session keys.
module SignupTracking
  extend ActiveSupport::Concern

  SIGNUP_INTENTS = %w[producer performer page].freeze
  SIGNUP_PLANS = %w[pro].freeze
  PLAN_INTERVALS = %w[month year].freeze

  included do
    before_action :capture_signup_intent
  end

  private

  # Last touch wins — intent is about what the visitor wants NOW, and the most
  # recent CTA they clicked is the best evidence of that.
  def capture_signup_intent
    # A sales lead's own link (LeadLinksController): who signed up, and the
    # free months that come with it.
    session[:signup_lead] = params[:lead].to_s if params[:lead].to_s.match?(/\A[a-zA-Z0-9]{6,20}\z/)
    intent = params[:intent].to_s
    return unless SIGNUP_INTENTS.include?(intent)

    session[:signup_intent] = intent
    remember_whose_page_brought_them if intent == "page"
    return unless intent == "producer" && SIGNUP_PLANS.include?(params[:plan].to_s)

    session[:signup_plan] = params[:plan].to_s
    session[:signup_plan_interval] =
      PLAN_INTERVALS.include?(params[:interval].to_s) ? params[:interval].to_s : "year"
  end

  # "Make yours" on a performer's page carries that page's address. Only a
  # page that is public is remembered; anything else is "no page".
  def remember_whose_page_brought_them
    owner = Person.find_by(public_key: params[:from].to_s, public_profile_enabled: true) if params[:from].present?
    session[:signup_from_page] = (owner.id if owner&.open_public_page_key)
  end

  # The performer whose page brought this visitor, while their page is public.
  def page_that_brought_them
    return nil unless session[:signup_intent] == "page" && session[:signup_from_page]

    Person.find_by(id: session[:signup_from_page], public_profile_enabled: true)
  end
end
