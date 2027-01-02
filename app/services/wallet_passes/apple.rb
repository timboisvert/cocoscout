# frozen_string_literal: true

module WalletPasses
  # Apple Wallet's keys: the Pass Type ID certificate from CocoScout's Apple
  # Developer account, its private key, and Apple's WWDR intermediate. They
  # come from the environment (or Rails credentials under wallet:), each as
  # PEM text or base64-encoded onto one line, and are never in the
  # repository:
  #
  #   APPLE_WALLET_PASS_CERT          the Pass Type ID certificate
  #   APPLE_WALLET_PASS_KEY           its private key
  #   APPLE_WALLET_PASS_KEY_PASSWORD  the key's passphrase, when it has one
  #   APPLE_WALLET_WWDR_CERT          Apple's WWDR intermediate (G4)
  #   APPLE_WALLET_PASS_TYPE_ID       the pass type, as registered with Apple
  #   APPLE_WALLET_TEAM_ID            the team ID
  #
  # Without all of them no Apple button is drawn and nothing is built or sent.
  module Apple
    NAMES = %w[APPLE_WALLET_PASS_CERT APPLE_WALLET_PASS_KEY APPLE_WALLET_WWDR_CERT APPLE_WALLET_PASS_TYPE_ID APPLE_WALLET_TEAM_ID].freeze
    # The certificate lasts a year. Passes already added keep working when it
    # runs out, but none can be made or changed, so Superadmin says so ahead.
    WARN_AHEAD = 30.days

    module_function

    def configured? = NAMES.all? { |name| value(name).present? }

    def pass_type_id = value("APPLE_WALLET_PASS_TYPE_ID")

    def team_id = value("APPLE_WALLET_TEAM_ID")

    def certificate = OpenSSL::X509::Certificate.new(decoded("APPLE_WALLET_PASS_CERT"))

    def wwdr = OpenSSL::X509::Certificate.new(decoded("APPLE_WALLET_WWDR_CERT"))

    def key = OpenSSL::PKey.read(decoded("APPLE_WALLET_PASS_KEY"), value("APPLE_WALLET_PASS_KEY_PASSWORD").to_s)

    def expires_at
      configured? ? certificate.not_after : nil
    rescue OpenSSL::OpenSSLError
      nil
    end

    # Superadmin's line, from 30 days before the certificate runs out; nil
    # while there is nothing to say.
    def warning(now = Time.current)
      return nil unless configured?

      expires = expires_at
      return "The Apple Wallet pass certificate can't be read, so tickets can't be added to Apple Wallet. Check APPLE_WALLET_PASS_CERT." unless expires
      return nil if expires > now + WARN_AHEAD

      day = expires.in_time_zone.strftime("%B %-d, %Y")
      if expires <= now
        "The Apple Wallet pass certificate ran out on #{day}. Passes already in Wallet still work, but tickets can't be added or kept current until it's renewed."
      else
        "The Apple Wallet pass certificate runs out on #{day}. Renew it before then, or tickets can't be added to Apple Wallet or kept current."
      end
    end

    def value(name) = WalletPasses.setting(name)

    def decoded(name)
      raw = value(name).to_s.strip
      raw.include?("BEGIN") ? raw.gsub("\\n", "\n") : Base64.decode64(raw)
    end
  end
end
