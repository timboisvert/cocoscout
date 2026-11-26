# frozen_string_literal: true

# A tool that registered itself to sign in to CocoScout's MCP server
# (dynamic client registration, RFC 7591): claude.ai and ChatGPT connectors.
# Public clients only: no secret, PKCE on every grant.
class OauthClient < ApplicationRecord
  has_many :oauth_grants, dependent: :delete_all
  has_many :api_keys, dependent: :nullify

  validates :uid, presence: true, uniqueness: true
  validates :name, presence: true, length: { maximum: 80 }
  validate :redirect_uris_are_safe

  before_validation { self.uid ||= SecureRandom.uuid }

  def redirect_allowed?(uri)
    redirect_uris.include?(uri.to_s)
  end

  private

  # https anywhere, or http only back to this computer (desktop tools).
  def redirect_uris_are_safe
    uris = Array(redirect_uris)
    errors.add(:redirect_uris, "are required") if uris.empty?
    uris.each do |uri|
      parsed = URI.parse(uri.to_s)
      ok = parsed.is_a?(URI::HTTPS) || (parsed.is_a?(URI::HTTP) && %w[localhost 127.0.0.1 [::1]].include?(parsed.host))
      errors.add(:redirect_uris, "must use https") unless ok && parsed.fragment.nil?
    rescue URI::InvalidURIError
      errors.add(:redirect_uris, "must be web addresses")
    end
  end
end
