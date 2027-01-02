# frozen_string_literal: true

# A buyer who proved their email for one organization (an emailed code,
# Ticketing::BuyerVerification) carries a thirty-day encrypted cookie for
# that organization. Memberships read it today; V1.6's buyer hub adds pages
# behind the same cookie.
module VerifiedBuyer
  extend ActiveSupport::Concern

  COOKIE_DAYS = 30

  included do
    helper_method :verified_buyer_email, :verified_membership_id, :current_membership if respond_to?(:helper_method)
  end

  def verified_buyer_email(organization)
    return nil unless organization

    data = cookies.encrypted["buyer_#{organization.id}"]
    data.is_a?(Hash) ? data["email"].presence : nil
  rescue StandardError
    nil
  end

  # membership: the browser came in holding one membership's own link (its
  # card, or the checkout that just paid for it) and proved nothing about
  # the email, which anyone can type at checkout. It is signed in to that
  # membership alone. A code from the email itself (no membership) proves
  # the email, and reaches every membership under it.
  def verify_buyer!(organization, email, membership: nil)
    value = { "email" => email.to_s.strip.downcase, "at" => Time.current.iso8601 }
    value["membership_id"] = membership.id if membership
    cookies.encrypted["buyer_#{organization.id}"] = { value: value, expires: COOKIE_DAYS.days.from_now, httponly: true, same_site: :lax }
  end

  # The one membership this browser is signed in to, when it came in by
  # that membership's link and not by a code sent to the email.
  def verified_membership_id(organization)
    return nil unless organization

    data = cookies.encrypted["buyer_#{organization.id}"]
    data.is_a?(Hash) ? data["membership_id"].presence : nil
  rescue StandardError
    nil
  end

  def forget_buyer!(organization)
    cookies.delete("buyer_#{organization.id}")
  end

  # The verified buyer's membership with this organization, if it's live.
  def current_membership(organization)
    return @current_membership if defined?(@current_membership) && @current_membership_org == organization&.id

    @current_membership_org = organization&.id
    email = verified_buyer_email(organization)
    scope = email && organization.ticket_memberships.live.where(holder_email: email)
    scope = scope.where(id: verified_membership_id(organization)) if scope && verified_membership_id(organization)
    @current_membership = scope && scope.includes(:level).order(ends_on: :desc).first
  end
end
