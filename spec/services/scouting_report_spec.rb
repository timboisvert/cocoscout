# frozen_string_literal: true

require "rails_helper"

# The Scouting Report's own rules: where a feature button goes, the link
# that stops it, which plan a reader is on, and what "tested" means.
RSpec.describe ScoutingReport, :scouting do
  let(:owner) { runner("Maria Okafor") }
  let(:organization) { create(:organization, :pro, name: "Stars & Garters", owner: owner) }

  it "names only features that are real organization pages" do
    described_class::FEATURES.each do |key, (words, path)|
      expect(words).to be_present
      route = Rails.application.routes.recognize_path(path, method: :get)
      expect(route[:controller]).to start_with("manage/"), "#{key} goes to #{path}, which is #{route[:controller]}"
    end
  end

  it "points a feature button at the link that opens it in the reader's organization, by key or by path" do
    by_key = described_class.feature_url("newsletters", organization, host: "cocoscout.test")
    expect(by_key).to eq("http://cocoscout.test/scouting-report/open/newsletters?o=#{organization.id}")
    expect(described_class.feature_url("/manage/newsletters", organization, host: "cocoscout.test")).to eq(by_key)
    expect(described_class.feature_url("newsletters", nil, host: "cocoscout.test")).to eq("http://cocoscout.test/scouting-report/open/newsletters")
    expect(described_class.feature_url("nothing", organization, host: "cocoscout.test")).to be_nil
  end

  it "reads Pro for an organization with Pro and Producer for everyone else" do
    expect(described_class.plan_for(organization)).to eq("pro")
    expect(described_class.plan_for(create(:organization))).to eq("producer")
    expect(described_class.plan_for(nil)).to be_nil
    expect(described_class.plan_label(organization)).to eq("Pro")
  end

  it "makes a stop link that finds its reader and nobody else" do
    token = described_class.stop_token(owner)
    expect(described_class.user_for_stop_token(token)).to eq(owner)
    expect(described_class.user_for_stop_token("#{token}x")).to be_nil
    expect(described_class.user_for_stop_token(owner.signed_id(purpose: :something_else))).to be_nil
    travel_to(3.years.from_now) { expect(described_class.user_for_stop_token(token)).to eq(owner) }
  end

  it "keeps CocoScout's mailing address on one line" do
    described_class.postal_address = "123 Example St\r\nChicago, IL 60601"
    expect(described_class.postal_address).to eq("123 Example St, Chicago, IL 60601")
    described_class.postal_address = "  "
    expect(described_class.postal_address).to be_nil
  end

  it "counts an issue as tested only while its words are the ones the test carried" do
    email = new_issue
    expect(described_class.tested?(email)).to be(false)
    ScoutingReportSender.test!(email, addresses: [ "tester@example.com" ])
    expect(described_class.tested?(email.reload)).to be(true)

    # Who it goes to isn't its words.
    email.update!(targets: email.targets.merge("plan" => "pro"))
    expect(described_class.tested?(email)).to be(true)

    email.update!(subject: "A new subject")
    expect(described_class.tested?(email)).to be(false)
  end

  it "gives a sent issue one address on the website" do
    email = new_issue(subject: "Newsletters are here!")
    expect(described_class.issue_param(email)).to eq("#{email.id}-newsletters-are-here")
    expect(described_class.issue_path(email)).to eq("/scouting-report/#{email.id}-newsletters-are-here")
  end
end
