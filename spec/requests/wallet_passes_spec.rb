# frozen_string_literal: true

require "rails_helper"

# Add to Apple Wallet and Add to Google Wallet on the order page, the
# ticket's own page, and the confirmation email, and Apple's web service
# that keeps a pass current (1.7 plan §5).
RSpec.describe "Tickets in a wallet", type: :request do
  include ActiveJob::TestHelper
  include_context "with tickets for a wallet"

  describe "the buttons" do
    it "aren't drawn at all with no wallet set up" do
      wallets
      get tickets_order_path(token: order.token)
      expect(response).to have_http_status(:ok)
      expect(response.body).not_to include("Wallet")
      get tickets_ticket_path(code: ticket.code)
      expect(response.body).not_to include("Wallet")
      expect(TicketOrderMailer.confirmation(order).html_part.body.to_s).not_to include("Wallet")
    end

    it "are on the order for all its tickets, under each ticket, and on the ticket's own page" do
      wallets(:apple, :google)
      get tickets_order_path(token: order.token)
      page = Nokogiri::HTML(response.body)
      badges = page.css("[data-wallet-badges] a")
      expect(badges.map { |a| a["href"] }).to eq([ tickets_order_wallet_apple_path(token: order.token), tickets_order_wallet_google_path(token: order.token) ])
      expect(badges.map { |a| a.at_css("img")["alt"] }).to eq([ "Add to Apple Wallet", "Add to Google Wallet" ])
      expect(response.body).to include("One tap adds both tickets to the wallet on your phone.")
      links = page.css("[data-wallet-links]")
      expect(links.size).to eq(2)
      expect(links.first.css("a").map { |a| [ a.text, a["href"] ] })
        .to eq([ [ "Add to Apple Wallet", tickets_ticket_wallet_apple_path(code: ticket.code) ], [ "Add to Google Wallet", tickets_ticket_wallet_google_path(code: ticket.code) ] ])

      get tickets_ticket_path(code: ticket.code)
      expect(Nokogiri::HTML(response.body).css("[data-wallet-badges] a").map { |a| a["href"] })
        .to eq([ tickets_ticket_wallet_apple_path(code: ticket.code), tickets_ticket_wallet_google_path(code: ticket.code) ])
    end

    it "show only the wallet that's set up, and none on a ticket that's no longer good" do
      wallets(:google)
      get tickets_order_path(token: order.token)
      expect(response.body).to include("Add to Google Wallet")
      expect(response.body).not_to include("Add to Apple Wallet")

      wallets(:apple, :google)
      ticket.update!(status: "refunded")
      get tickets_ticket_path(code: ticket.code)
      expect(response.body).not_to include("Wallet")
      get tickets_order_path(token: order.token)
      expect(response.body).to include("One tap adds your ticket to the wallet on your phone.")
    end

    it "leave Apple's off an order too big for one bundle, and keep each ticket's own" do
      wallets(:apple, :google)
      9.times { create(:ticket, ticket_order: order, ticket_tier: general) }
      get tickets_order_path(token: order.token)
      page = Nokogiri::HTML(response.body)
      expect(page.css("[data-wallet-badges] a").map { |a| a["href"] }).to eq([ tickets_order_wallet_google_path(token: order.token) ])
      expect(page.css("[data-wallet-links]").size).to eq(11)
    end

    it "are in the confirmation email, with Apple's line under them" do
      wallets(:apple, :google)
      mail = TicketOrderMailer.confirmation(order)
      html = mail.html_part.body.to_s
      expect(html).to include("http://example.com/tickets/orders/#{order.token}/wallet/apple", "http://example.com/tickets/orders/#{order.token}/wallet/google",
                              "To add these tickets to Wallet, open this email on your iPhone.")
      expect(mail.attachments.map(&:filename)).to include("add-to-apple-wallet.png", "add-to-google-wallet.png")

      tickets.last.update!(status: "refunded")
      expect(TicketOrderMailer.confirmation(order.reload).html_part.body.to_s).to include("To add this ticket to Wallet, open this email on your iPhone.")

      wallets(:google)
      html = TicketOrderMailer.confirmation(order).html_part.body.to_s
      expect(html).to include("/wallet/google")
      expect(html).not_to include("/wallet/apple", "open this email on your iPhone")
    end
  end

  describe "Add to Apple Wallet" do
    before { wallets(:apple) }

    it "hands over one ticket's signed pass" do
      get tickets_ticket_wallet_apple_path(code: ticket.code)
      expect(response).to have_http_status(:ok)
      expect(response.media_type).to eq("application/vnd.apple.pkpass")
      files = unzipped(response.body)
      expect_signed_pass(files)
      expect(JSON.parse(files["pass.json"])["serialNumber"]).to eq(ticket.reload.wallet_pass.serial)
    end

    it "hands over an order's tickets as one bundle, and the same passes the next time" do
      get tickets_order_wallet_apple_path(token: order.token)
      expect(response.media_type).to eq("application/vnd.apple.pkpasses")
      expect(unzipped(response.body).keys).to eq(%w[ticket-1.pkpass ticket-2.pkpass])
      expect { get tickets_order_wallet_apple_path(token: order.token) }.not_to change(WalletPass, :count)
    end

    it "is a single pass for an order of one" do
      tickets.last.update!(status: "refunded")
      get tickets_order_wallet_apple_path(token: order.token)
      expect(response.media_type).to eq("application/vnd.apple.pkpass")
    end

    it "adds the ticket that replaced an older code" do
      replacement = create(:ticket, ticket_order: order, ticket_tier: general)
      ticket.update!(status: "exchanged", replaced_by: replacement)
      get tickets_ticket_wallet_apple_path(code: ticket.code)
      expect(JSON.parse(unzipped(response.body)["pass.json"])["barcodes"].first["message"]).to end_with("/tickets/v/#{replacement.code}")
    end

    it "goes back to the tickets with a reason when there's nothing to add or no wallet" do
      ticket.update!(status: "refunded")
      get tickets_ticket_wallet_apple_path(code: ticket.code)
      expect(response).to redirect_to(tickets_ticket_path(code: ticket.code))
      expect(flash[:alert]).to eq("We couldn't add that to your wallet. Your tickets are still here, and the code on each one gets you in.")

      wallets
      get tickets_order_wallet_apple_path(token: order.token)
      expect(response).to redirect_to(tickets_order_path(token: order.token))
      get tickets_order_wallet_google_path(token: order.token)
      expect(response).to redirect_to(tickets_order_path(token: order.token))
    end
  end

  describe "Add to Google Wallet" do
    before { wallets(:google) }

    it "gives Google the tickets and sends the buyer to its save page" do
      allow(WalletPasses::Google).to receive(:request).and_return(WalletPasses::Google::Response.new(status: 200, body: "{}"))
      get tickets_order_wallet_google_path(token: order.token)
      expect(response).to have_http_status(:found)
      expect(response.location).to start_with("https://pay.google.com/gp/v/save/")
      expect(WalletPass.in_google.count).to eq(2)

      get tickets_ticket_wallet_google_path(code: ticket.code)
      claims, = JWT.decode(response.location.delete_prefix("https://pay.google.com/gp/v/save/"), WalletTestKeys.google_key.public_key, true, algorithm: "RS256")
      expect(claims.dig("payload", "eventTicketObjects").size).to eq(1)
    end

    it "goes back to the tickets when Google can't be reached" do
      allow(WalletPasses::Google).to receive(:request).and_raise(Net::OpenTimeout)
      get tickets_order_wallet_google_path(token: order.token)
      expect(response).to redirect_to(tickets_order_path(token: order.token))
      expect(flash[:alert]).to start_with("We couldn't add that to your wallet.")
    end
  end

  describe "Apple's web service" do
    before { wallets(:apple) }

    let(:pass) { WalletPasses.for(ticket) }
    let(:type) { "pass.com.example.ticket" }
    let(:auth) { { "Authorization" => "ApplePass #{pass.auth_token}" } }
    let(:registration_path) { "/wallet/apple/v1/devices/device-abc/registrations/#{type}/#{pass.serial}" }

    it "registers a phone for a pass once, and forgets it when asked" do
      post registration_path, params: { pushToken: "push-1" }, headers: auth, as: :json
      expect(response).to have_http_status(:created)
      post registration_path, params: { pushToken: "push-2" }, headers: auth, as: :json
      expect(response).to have_http_status(:ok)
      expect(pass.registrations.pluck(:device_library_identifier, :push_token)).to eq([ %w[device-abc push-2] ])

      delete registration_path, headers: auth
      expect(response).to have_http_status(:ok)
      expect(pass.registrations.count).to eq(0)
    end

    it "turns away a wrong token, a wrong pass type, and an unknown pass" do
      post registration_path, params: { pushToken: "push-1" }, headers: { "Authorization" => "ApplePass nope" }, as: :json
      expect(response).to have_http_status(:unauthorized)
      post registration_path, params: { pushToken: "push-1" }, as: :json
      expect(response).to have_http_status(:unauthorized)
      post "/wallet/apple/v1/devices/device-abc/registrations/pass.other/#{pass.serial}", params: { pushToken: "p" }, headers: auth, as: :json
      expect(response).to have_http_status(:unauthorized)
      get "/wallet/apple/v1/passes/#{type}/no-such-serial", headers: auth
      expect(response).to have_http_status(:unauthorized)
      expect(WalletPassRegistration.count).to eq(0)
    end

    it "lists the passes on a phone that changed since its tag" do
      get "/wallet/apple/v1/devices/device-abc/registrations/#{type}"
      expect(response).to have_http_status(:no_content)

      other = WalletPasses.for(tickets.last)
      [ pass, other ].each { |each| each.registrations.create!(device_library_identifier: "device-abc", push_token: "push-1") }
      get "/wallet/apple/v1/devices/device-abc/registrations/#{type}"
      body = response.parsed_body
      expect(body["serialNumbers"]).to match_array([ pass.serial, other.serial ])
      tag = body["lastUpdated"]

      get "/wallet/apple/v1/devices/device-abc/registrations/#{type}", params: { passesUpdatedSince: tag }
      expect(response).to have_http_status(:no_content)

      WalletPasses.changed!([ ticket ])
      get "/wallet/apple/v1/devices/device-abc/registrations/#{type}", params: { passesUpdatedSince: tag }
      expect(response.parsed_body["serialNumbers"]).to eq([ pass.serial ])
      expect(response.parsed_body["lastUpdated"].to_i).to be > tag.to_i
    end

    it "hands over the pass as it is now, or says nothing changed" do
      pass.update_columns(changed_at: 1.hour.ago)
      get "/wallet/apple/v1/passes/#{type}/#{pass.serial}", headers: auth
      expect(response).to have_http_status(:ok)
      expect(response.media_type).to eq("application/vnd.apple.pkpass")
      expect_signed_pass(unzipped(response.body))
      last_modified = response.headers["Last-Modified"]

      get "/wallet/apple/v1/passes/#{type}/#{pass.serial}", headers: auth.merge("If-Modified-Since" => last_modified)
      expect(response).to have_http_status(:not_modified)

      ticket.update!(status: "refunded")
      WalletPasses.changed!([ ticket ])
      get "/wallet/apple/v1/passes/#{type}/#{pass.serial}", headers: auth.merge("If-Modified-Since" => last_modified)
      expect(response).to have_http_status(:ok)
      expect(JSON.parse(unzipped(response.body)["pass.json"])["voided"]).to be(true)
    end

    it "takes a phone's log" do
      post "/wallet/apple/v1/log", params: { logs: [ "a pass wouldn't open" ] }, as: :json
      expect(response).to have_http_status(:ok)
    end
  end

  describe "telling the phones" do
    before { wallets(:apple) }

    it "sends each phone one empty notice, and forgets a phone that let the pass go" do
      first = WalletPasses.for(ticket)
      second = WalletPasses.for(tickets.last)
      first.registrations.create!(device_library_identifier: "phone-1", push_token: "token-1")
      second.registrations.create!(device_library_identifier: "phone-1", push_token: "token-1")
      first.registrations.create!(device_library_identifier: "phone-2", push_token: "token-2")

      push = instance_double(WalletPasses::ApplePush, close: nil)
      allow(WalletPasses::ApplePush).to receive(:new).and_return(push)
      allow(push).to receive(:deliver).with("token-1").and_return(WalletPasses::ApplePush::Result.new(status: 200, reason: nil))
      allow(push).to receive(:deliver).with("token-2").and_return(WalletPasses::ApplePush::Result.new(status: 410, reason: "Unregistered"))

      WalletPassApplePushJob.perform_now([ first.id, second.id ])

      expect(push).to have_received(:deliver).twice
      expect(WalletPassRegistration.pluck(:push_token).uniq).to eq([ "token-1" ])
    end
  end
end
