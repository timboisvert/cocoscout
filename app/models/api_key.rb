# frozen_string_literal: true

# A key to the CocoScout API (plan: ~/.claude/plans/cocoscout-api.md).
#
# Two kinds:
#   key         an owner or manager made it in Organization settings →
#               Integrations, named for the tool it goes into ("Our website").
#               It never expires; it stops when revoked or when the
#               organization leaves Pro.
#   connection  a tool like Claude or ChatGPT signed in through the MCP
#               sign-in (OauthGrant). Its token lasts a day and is renewed
#               with its refresh token.
#
# access: "read" (look, never change) or "write" (read and write).
# mode:   "live", or "test" for a test key, whose writes are tried and then
#         undone (Api::TestMode), so nothing real changes.
#
# The token is shown once and kept only as a digest, like AppSession.
class ApiKey < ApplicationRecord
  ACCESS = %w[read write].freeze
  MODES = %w[live test].freeze
  KINDS = %w[key connection].freeze
  CONNECTION_TOKEN_LIFETIME = 1.day
  PREFIX = { "live" => "cs_live_", "test" => "cs_test_" }.freeze

  belongs_to :organization
  belongs_to :created_by_user, class_name: "User", optional: true
  belongs_to :revoked_by_user, class_name: "User", optional: true
  belongs_to :oauth_client, optional: true
  has_many :api_requests, dependent: :delete_all
  has_many :idempotency_keys, dependent: :delete_all
  has_many :ticket_orders, dependent: :nullify
  has_many :course_registrations, dependent: :nullify

  validates :name, presence: true, length: { maximum: 80 }
  validates :access, inclusion: { in: ACCESS }
  validates :mode, inclusion: { in: MODES }
  validates :kind, inclusion: { in: KINDS }

  scope :active, -> { where(revoked_at: nil) }
  scope :keys, -> { where(kind: "key") }
  scope :connections, -> { where(kind: "connection") }

  # Returns [api_key, token]; the token is never stored.
  def self.issue!(organization:, name:, access:, mode: "live", kind: "key", created_by: nil, oauth_client: nil)
    token = PREFIX.fetch(mode) + SecureRandom.base58(32)
    key = create!(organization: organization, name: name.to_s.squish.truncate(80), access: access, mode: mode, kind: kind,
                  created_by_user: created_by, oauth_client: oauth_client, token_digest: digest(token), token_last4: token.last(4),
                  token_expires_at: kind == "connection" ? CONNECTION_TOKEN_LIFETIME.from_now : nil)
    [ key, token ]
  end

  # The live key for a bearer token, or nil. Revoked and expired keys are nil.
  def self.authenticate(token)
    return nil if token.blank? || !token.start_with?("cs_")

    key = active.includes(:organization).find_by(token_digest: digest(token))
    return nil unless key
    return nil if key.token_expires_at && key.token_expires_at <= Time.current

    key
  end

  def self.digest(token)
    OpenSSL::Digest::SHA256.hexdigest(token.to_s)
  end

  # A connection's new access token (and refresh token): returns both.
  def rotate_connection_tokens!
    access_token = PREFIX.fetch(mode) + SecureRandom.base58(32)
    refresh_token = "cs_refresh_" + SecureRandom.base58(40)
    update!(token_digest: self.class.digest(access_token), token_last4: access_token.last(4),
            token_expires_at: CONNECTION_TOKEN_LIFETIME.from_now, refresh_token_digest: self.class.digest(refresh_token))
    [ access_token, refresh_token ]
  end

  def write? = access == "write"
  def test? = mode == "test"
  def connection? = kind == "connection"
  def revoked? = revoked_at.present?

  def revoke!(by: nil)
    update!(revoked_at: Time.current, revoked_by_user: by)
  end

  # Writes last_used_at at most once a minute, so a busy key isn't a write a request.
  def touch_used!(ip)
    return if last_used_at && last_used_at > 1.minute.ago

    update_columns(last_used_at: Time.current, last_used_ip: ip)
  end

  def masked_token = "#{PREFIX.fetch(mode)}…#{token_last4}"

  def access_words = write? ? "Read and write" : "Read-only"

  # How CocoScout names what this key did ("Issued by Our website (API)").
  def attribution
    connection? ? "#{name} (connected tool)" : "#{name} (API)"
  end
end
