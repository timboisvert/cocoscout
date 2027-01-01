# frozen_string_literal: true

require "rails_helper"

# Google Wallet over REST: a class per date, an object per ticket, and the
# signed link that saves an order's tickets. Google itself is never reached
# here; the service account's key is made in memory for the run.
RSpec.describe WalletPasses::Google do
  include_context "with tickets for a wallet"

  before { wallets(:google) }

  let(:passes) { tickets.map { |each| WalletPasses.for(each) } }
  let(:ok) { described_class::Response.new(status: 200, body: "{}") }

  it "names the date and each ticket under the issuer, apart from production's" do
    expect(described_class.class_id(listing)).to eq("3388000000000000001.test-date-#{listing.id}")
    expect(described_class.object_id_for(passes.first)).to eq("3388000000000000001.test-ticket-#{passes.first.serial}")
  end

  it "describes the date: the show, its times, and the organization" do
    json = described_class.class_json(listing)
    expect(json).to include(id: described_class.class_id(listing), issuerName: "Stars & Garters", reviewStatus: "UNDER_REVIEW",
                            hexBackgroundColor: "#ffffff")
    expect(json[:eventName]).to eq({ defaultValue: { language: "en-US", value: listing.display_title } })
    expect(Time.iso8601(json[:dateTime][:start])).to eq(show.date_and_time.change(usec: 0))
  end

  it "describes the ticket: its code, type, holder, and state" do
    json = described_class.object_json(passes.first)
    expect(json).to include(classId: described_class.class_id(listing), state: "ACTIVE", ticketHolderName: "Avery Buyer", ticketNumber: ticket.code)
    expect(json[:barcode]).to eq({ type: "QR_CODE", value: "http://example.com/tickets/v/#{ticket.code}" })
    expect(json[:reservationInfo]).to eq({ confirmationCode: order.code })

    ticket.update!(status: "checked_in", checked_in_at: Time.current)
    expect(described_class.object_json(WalletPass.find(passes.first.id))[:state]).to eq("COMPLETED")
    %w[refunded void exchanged].each do |status|
      ticket.update!(status: status)
      expect(described_class.object_json(WalletPass.find(passes.first.id))[:state]).to eq("INACTIVE")
    end
  end

  it "gives Google the date and the tickets, then one signed link for the whole order" do
    calls = []
    allow(described_class).to receive(:request) { |verb, path, _body| calls << [ verb, path ] and ok }

    url = described_class.save_url(passes)

    expect(calls).to eq([ [ :post, "/eventTicketClass" ], [ :post, "/eventTicketObject" ], [ :post, "/eventTicketObject" ] ])
    expect(passes.map { |pass| pass.reload.google_saved_at }).to all(be_present)
    expect(url).to start_with("https://pay.google.com/gp/v/save/")
    claims, header = JWT.decode(url.delete_prefix("https://pay.google.com/gp/v/save/"), WalletTestKeys.google_key.public_key, true, algorithm: "RS256")
    expect(header["alg"]).to eq("RS256")
    expect(claims).to include("iss" => "wallet@example.iam.gserviceaccount.com", "aud" => "google", "typ" => "savetowallet")
    expect(claims.dig("payload", "eventTicketObjects")).to eq(passes.map { |pass| { "id" => described_class.object_id_for(pass) } })
  end

  it "changes what Google already has, and stops on an answer that isn't a yes" do
    exists = described_class::Response.new(status: 409, body: "{}")
    calls = []
    allow(described_class).to receive(:request) { |verb, path, _body| calls << [ verb, path ] and (verb == :post ? exists : ok) }
    described_class.save_url(passes.first(1))
    expect(calls).to eq([ [ :post, "/eventTicketClass" ], [ :patch, "/eventTicketClass/#{described_class.class_id(listing)}" ],
                          [ :post, "/eventTicketObject" ], [ :patch, "/eventTicketObject/#{described_class.object_id_for(passes.first)}" ] ])

    allow(described_class).to receive(:request).and_return(described_class::Response.new(status: 403, body: "no"))
    expect { described_class.save_url(passes.first(1)) }.to raise_error(described_class::Error, /403/)
  end

  it "sends a changed ticket as a PATCH, and only the ones Google was given" do
    patched = []
    allow(described_class).to receive(:request) { |verb, path, body| patched << [ verb, path, body[:state] ] and ok }
    passes.first.update!(google_saved_at: Time.current)
    ticket.update!(status: "refunded")

    WalletPassGoogleUpdateJob.perform_now(passes.map(&:id))

    expect(patched).to eq([ [ :patch, "/eventTicketObject/#{described_class.object_id_for(passes.first)}", "INACTIVE" ] ])
  end

  it "brings the date up to date with a message when it moved or was canceled" do
    sent = []
    allow(described_class).to receive(:request) { |verb, path, body| sent << [ verb, path, body ] and ok }

    WalletPassGoogleClassJob.perform_now(listing.id, "moved")
    expect(sent.map { |call| call.first(2) }).to eq([ [ :patch, "/eventTicketClass/#{described_class.class_id(listing)}" ],
                                                      [ :post, "/eventTicketClass/#{described_class.class_id(listing)}/addMessage" ] ])
    expect(sent.last.last[:message]).to include(header: "This show changed", messageType: "TEXT_AND_NOTIFY")
    expect(sent.last.last[:message][:body]).to start_with("#{listing.display_title} is now ")

    show.update_columns(canceled: true)
    sent.clear
    WalletPassGoogleClassJob.perform_now(listing.id, "canceled")
    expect(sent.last.last[:message]).to include(header: "This show was canceled")

    sent.clear
    WalletPassGoogleClassJob.perform_now(listing.id, nil)
    expect(sent.size).to eq(1)
  end

  it "does nothing without its keys" do
    wallets
    allow(described_class).to receive(:request)
    WalletPassGoogleUpdateJob.perform_now(passes.map(&:id))
    WalletPassGoogleClassJob.perform_now(listing.id, "moved")
    expect(described_class).not_to have_received(:request)
  end
end
