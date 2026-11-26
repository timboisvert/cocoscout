# frozen_string_literal: true

# One sign-in from a tool (OauthClient): a manager signed in, chose the
# organization and what the tool may do, and the tool got a code to trade for
# tokens. The code works once, for ten minutes, and only with the PKCE
# verifier that made its challenge.
class OauthGrant < ApplicationRecord
  CODE_LIFETIME = 10.minutes

  belongs_to :oauth_client
  belongs_to :user
  belongs_to :organization

  validates :access, inclusion: { in: ApiKey::ACCESS }

  # Returns [grant, code].
  def self.start!(client:, user:, organization:, access:, code_challenge:, redirect_uri:, resource: nil)
    code = SecureRandom.base58(40)
    grant = create!(oauth_client: client, user: user, organization: organization, access: access, code_challenge: code_challenge,
                    redirect_uri: redirect_uri, resource: resource, code_digest: ApiKey.digest(code), expires_at: CODE_LIFETIME.from_now)
    [ grant, code ]
  end

  def self.redeem(code)
    where(used_at: nil).where("expires_at > ?", Time.current).find_by(code_digest: ApiKey.digest(code))
  end

  # PKCE S256: BASE64URL(SHA256(verifier)) == challenge.
  def verifier_matches?(verifier)
    return false if verifier.blank?

    computed = Base64.urlsafe_encode64(OpenSSL::Digest::SHA256.digest(verifier), padding: false)
    ActiveSupport::SecurityUtils.secure_compare(computed, code_challenge)
  end
end
