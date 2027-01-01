# frozen_string_literal: true

# Throwaway keys for the wallet specs, made in memory on each run: a little
# certificate authority standing in for Apple's WWDR, a pass certificate it
# signed, and a Google service account. Nothing real, and nothing on disk
# (the repository is public).
module WalletTestKeys
  module_function

  def apple
    @apple ||= begin
      ca_key = OpenSSL::PKey::RSA.new(2048)
      ca = certificate("/CN=Test WWDR", ca_key, serial: 1)
      ca.issuer = ca.subject
      extensions = OpenSSL::X509::ExtensionFactory.new(ca, ca)
      ca.add_extension(extensions.create_extension("basicConstraints", "CA:TRUE", true))
      ca.sign(ca_key, OpenSSL::Digest.new("SHA256"))

      key = OpenSSL::PKey::RSA.new(2048)
      pass = certificate("/UID=pass.com.example.ticket/CN=Pass Type ID: pass.com.example.ticket", key, serial: 2)
      pass.issuer = ca.subject
      pass.sign(ca_key, OpenSSL::Digest.new("SHA256"))
      { ca: ca, certificate: pass, key: key }
    end
  end

  def certificate(subject, key, serial:, not_after: 1.year.from_now)
    cert = OpenSSL::X509::Certificate.new
    cert.version = 2
    cert.serial = serial
    cert.subject = OpenSSL::X509::Name.parse(subject)
    cert.public_key = key.public_key
    cert.not_before = 1.day.ago
    cert.not_after = not_after
    cert
  end

  # A pass certificate like apple's, ending when asked (the Superadmin warning).
  def apple_certificate_ending(at)
    cert = certificate("/CN=Pass Type ID: pass.com.example.ticket", apple[:key], serial: 3, not_after: at)
    cert.issuer = apple[:ca].subject
    cert.sign(OpenSSL::PKey::RSA.new(2048), OpenSSL::Digest.new("SHA256"))
    cert
  end

  def apple_env(certificate: apple[:certificate])
    { "APPLE_WALLET_PASS_CERT" => certificate.to_pem,
      # Base64 on one line, the way .kamal/secrets would carry it.
      "APPLE_WALLET_PASS_KEY" => Base64.strict_encode64(apple[:key].to_pem),
      "APPLE_WALLET_WWDR_CERT" => apple[:ca].to_pem,
      "APPLE_WALLET_PASS_TYPE_ID" => "pass.com.example.ticket",
      "APPLE_WALLET_TEAM_ID" => "TEAM123456" }
  end

  def google_key
    @google_key ||= OpenSSL::PKey::RSA.new(2048)
  end

  def google_env
    { "GOOGLE_WALLET_ISSUER_ID" => "3388000000000000001",
      "GOOGLE_WALLET_SERVICE_ACCOUNT_JSON" => { type: "service_account", project_id: "example", client_email: "wallet@example.iam.gserviceaccount.com",
                                                private_key: google_key.to_pem }.to_json }
  end

  NAMES = %w[APPLE_WALLET_PASS_CERT APPLE_WALLET_PASS_KEY APPLE_WALLET_PASS_KEY_PASSWORD APPLE_WALLET_WWDR_CERT APPLE_WALLET_PASS_TYPE_ID
             APPLE_WALLET_TEAM_ID GOOGLE_WALLET_ISSUER_ID GOOGLE_WALLET_SERVICE_ACCOUNT_JSON].freeze

  # In an example: the wallets that are set up for it.
  #   wallets(:apple, :google)   wallets(:apple)   wallets
  module Examples
    def wallets(*which, **extra)
      env = ENV.to_h.except(*WalletTestKeys::NAMES)
      env.merge!(WalletTestKeys.apple_env) if which.include?(:apple)
      env.merge!(WalletTestKeys.google_env) if which.include?(:google)
      stub_const("ENV", env.merge(extra))
    end

    # The files inside a .pkpass or .pkpasses, by name.
    def unzipped(bytes)
      files = {}
      Zip::File.open_buffer(StringIO.new(bytes)) { |zip| zip.each { |entry| files[entry.name] = entry.get_input_stream.read } }
      files
    end

    # Apple's check of a pass: every file's SHA-1 is in the manifest, and the
    # manifest's signature is the pass certificate's, under the authority.
    def expect_signed_pass(files)
      manifest = JSON.parse(files.fetch("manifest.json"))
      expect(manifest.keys).to match_array(files.keys - %w[manifest.json signature])
      manifest.each { |name, sha| expect(Digest::SHA1.hexdigest(files.fetch(name))).to eq(sha) }

      signature = OpenSSL::PKCS7.new(files.fetch("signature"))
      store = OpenSSL::X509::Store.new
      store.add_cert(WalletTestKeys.apple[:ca])
      expect(signature.verify([], store, files.fetch("manifest.json"), OpenSSL::PKCS7::DETACHED | OpenSSL::PKCS7::BINARY)).to be(true)
      expect(signature.certificates.map { |cert| cert.subject.to_s }).to include(WalletTestKeys.apple[:certificate].subject.to_s, WalletTestKeys.apple[:ca].subject.to_s)
      # A changed file no longer matches what was signed.
      expect(signature.verify([], store, files.fetch("manifest.json") + " ", OpenSSL::PKCS7::DETACHED | OpenSSL::PKCS7::BINARY)).to be(false)
    end
  end
end

RSpec.configure { |config| config.include WalletTestKeys::Examples }
