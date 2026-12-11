# frozen_string_literal: true

require "rails_helper"

RSpec.describe NativeAppVersion do
  let(:v1_ios) { "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 Hotwire Native iOS; Turbo Native iOS; bridge-components: [form menu]" }
  let(:v1_1_ios) { "CocoScout/1.1 (12; nav 2) #{v1_ios}" }
  let(:tap_to_pay_android) { "Mozilla/5.0 (Linux; Android 14) Hotwire Native Android; Turbo Native Android; bridge-components: [form menu tap-to-pay]" }
  let(:browser) { "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 Safari/605.1.15" }

  it "reads a V1 install as generation 1, whatever its version" do
    expect(described_class.nav(v1_ios)).to eq(1)
    expect(described_class.nav(tap_to_pay_android)).to eq(1)
    expect(described_class.production_mode?(v1_ios)).to be(false)
  end

  it "reads a V1.1 build's marker" do
    expect(described_class.nav(v1_1_ios)).to eq(2)
    expect(described_class.version(v1_1_ios)).to eq("1.1")
    expect(described_class.production_mode?(v1_1_ios)).to be(true)
  end

  it "offers the door's Sound switch in browsers and in builds that say they take it" do
    expect(described_class.door_sound?(browser)).to be(true)
    expect(described_class.door_sound?(v1_1_ios)).to be(false)
    expect(described_class.door_sound?(v1_1_ios.sub("(12; nav 2)", "(12; nav 2) CocoMenu/bar CocoAuth/1 CocoDoorSound/1"))).to be(true)
  end

  # iPhone builds before "CocoSections/2" could leave the Section menu's
  # button over every page that came after (Tim, 2026-11-28).
  it "keeps the phone's own Section menu from iPhone builds that could leave its button behind" do
    released = v1_1_ios.sub("(12; nav 2)", "(12; nav 2) CocoMenu/bar CocoAuth/1 CocoDoorSound/1").sub("[form menu]", "[form menu sections]")
    expect(described_class.sections_menu?(released)).to be(false)
    expect(described_class.sections_menu?(released.sub("CocoDoorSound/1", "CocoDoorSound/1 CocoSections/2"))).to be(true)
    expect(described_class.sections_menu?(tap_to_pay_android)).to be(true)
    expect(described_class.sections_menu?(browser)).to be(true)
  end

  it "knows the iPhone app on an iPad by its own marker, since an iPad's web view says Mac" do
    expect(described_class.ipad?(v1_1_ios)).to be(false)
    expect(described_class.ipad?(v1_1_ios + " CocoDoorSaved/1 CocoDevice/iPad")).to be(true)
    expect(described_class.ipad?(browser)).to be(false)
  end

  it "leaves browsers outside the app, with production mode" do
    expect(described_class.nav(browser)).to be_nil
    expect(described_class.production_mode?(browser)).to be(true)
  end

  # V1 sent all of Manage to the browser until 1.4 claimed /manage links (Tim,
  # 2026-11-22); since then both keep Manage in the app and send billing out.
  it "keeps Manage in the app for V1 and generation 2, and sends billing to the browser" do
    v1 = JSON.parse(Rails.public_path.join("hotwire-native/path-configuration.json").read)
    v2 = JSON.parse(Rails.public_path.join("hotwire-native/nav-2/path-configuration.json").read)
    safari = ->(config) { config["rules"].select { |r| r.dig("properties", "open_in") == "safari" }.flat_map { |r| r["patterns"] } }
    expect(safari.(v1)).not_to include("^/manage")
    expect(safari.(v1)).to include("^/manage/billing", "^/manage/organizations/[^/]+/section/billing")
    expect(safari.(v2)).not_to include("^/manage")
    expect(safari.(v2)).to include("^/manage/billing")
    # Superadmin opens in the app from generation 2 (Tim, 2026-11-14); V1 keeps sending it out.
    expect(safari.(v2)).not_to include("^/superadmin")
    # Pro isn't sold in the apps (Tim, 2026-10-20): billing opens the website.
    billing = Rails.application.routes.url_helpers.section_manage_organization_path(7, section: "billing")
    expect(safari.(v2).any? { |pattern| billing.match?(Regexp.new(pattern)) }).to be(true)
  end
end
