# frozen_string_literal: true

require "rails_helper"

# A ticket as an Apple Wallet pass, built by hand: the files, the manifest of
# their hashes, and the signature Apple checks. The certificate here is made
# in memory for the run (WalletTestKeys); a real one is only ever tried on a
# real phone.
RSpec.describe WalletPasses::ApplePass do
  include_context "with tickets for a wallet"

  before { wallets(:apple) }

  let(:pass) { WalletPasses.for(ticket) }

  it "is a signed pass whose manifest names every file" do
    files = unzipped(described_class.new(pass).to_pkpass)
    expect(files.keys).to include("pass.json", "manifest.json", "signature", "icon.png", "icon@2x.png", "icon@3x.png")
    expect_signed_pass(files)
  end

  it "carries the ticket's own code and what the ticket says" do
    ticket.update!(holder_name: "Sam Holder")
    json = JSON.parse(unzipped(described_class.new(pass).to_pkpass).fetch("pass.json"))

    expect(json).to include("formatVersion" => 1, "passTypeIdentifier" => "pass.com.example.ticket", "teamIdentifier" => "TEAM123456",
                            "serialNumber" => pass.serial, "organizationName" => "Stars & Garters", "logoText" => "Stars & Garters",
                            "description" => "Ticket for #{listing.display_title}")
    expect(json["barcodes"]).to eq([ { "format" => "PKBarcodeFormatQR", "message" => "http://example.com/tickets/v/#{ticket.code}", "messageEncoding" => "iso-8859-1" } ])
    expect(json).not_to have_key("voided")
    expect(json["backgroundColor"]).to eq("rgb(255, 255, 255)")

    ticket_fields = json.fetch("eventTicket")
    expect(ticket_fields["primaryFields"].first).to include("value" => listing.display_title)
    expect(ticket_fields["secondaryFields"].first).to include("key" => "when", "changeMessage" => "Now %@", "ignoresTimeZone" => true)
    expect(Time.iso8601(ticket_fields["secondaryFields"].first["value"])).to eq(show.date_and_time.change(usec: 0))
    expect(ticket_fields["auxiliaryFields"].map { |field| field.values_at("key", "value") }).to eq([ %w[type General], [ "holder", "Sam Holder" ] ])
    expect(ticket_fields["backFields"].map { |field| field["key"] }).to include("order", "tickets")
    expect(json["semantics"]).to include("eventName" => listing.display_title, "attendeeName" => "Sam Holder")
  end

  # The web service is only named where Apple would call it: over HTTPS.
  it "names the web service and the pass's token where the site is HTTPS" do
    expect(described_class.new(pass).json).not_to have_key(:webServiceURL)

    allow(Rails.application.config.action_mailer).to receive(:default_url_options).and_return({ host: "cocoscout.com", protocol: "https" })
    json = described_class.new(pass).json
    expect(json).to include(webServiceURL: "https://cocoscout.com/wallet/apple", authenticationToken: pass.auth_token)
    expect(json[:barcodes].first[:message]).to eq("https://cocoscout.com/tickets/v/#{ticket.code}")
  end

  it "says a checked-in ticket was used, and voids a refunded one" do
    ticket.update!(status: "checked_in", checked_in_at: Time.current)
    used = described_class.new(WalletPasses.for(ticket.reload)).json
    expect(used[:eventTicket][:auxiliaryFields]).to include({ key: "status", label: "Status", value: "Checked in" })
    expect(used).not_to have_key(:voided)

    ticket.update!(status: "refunded")
    refunded = described_class.new(WalletPass.find(pass.id)).json
    expect(refunded[:voided]).to be(true)
    expect(refunded[:eventTicket][:backFields].first).to include(key: "notice", value: "This ticket is no longer valid.")
  end

  it "wears the date's page colors" do
    profile.update!(page_background_color: "#101820", page_heading_color: "#f2aa4c", page_text_color: "#cccccc")
    json = described_class.new(pass).json
    expect(json.values_at(:backgroundColor, :foregroundColor, :labelColor)).to eq([ "rgb(16, 24, 32)", "rgb(242, 170, 76)", "rgb(204, 204, 204)" ])
  end

  it "bundles an order's passes, each one signed" do
    passes = tickets.map { |each| WalletPasses.for(each) }
    bundle = unzipped(described_class.bundle(passes))
    expect(bundle.keys).to eq(%w[ticket-1.pkpass ticket-2.pkpass])
    serials = bundle.values.map do |bytes|
      files = unzipped(bytes)
      expect_signed_pass(files)
      JSON.parse(files.fetch("pass.json")).fetch("serialNumber")
    end
    expect(serials).to eq(passes.map(&:serial))
  end
end
