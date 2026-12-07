# frozen_string_literal: true

require "rails_helper"

# What an issue did: copies, opens, clicks by link, by organization, and
# how many organizations opened a feature from it within a week.
RSpec.describe ScoutingReportStats, :scouting do
  let(:maria) { runner("Maria Okafor") }
  let(:sam) { runner("Sam Reyes") }
  let(:lee) { runner("Lee Park") }
  let!(:pro) { create(:organization, :pro, name: "Stars & Garters", owner: maria) }
  let!(:producer) { create(:organization, name: "The Holly Problem", owner: sam) }
  let(:superadmin) { create(:user, email_address: User::SUPERADMIN_EMAILS.first) }
  let(:email) do
    create(:organization_role, :manager, user: lee, organization: pro)
    ready_issue.tap do |issue|
      ScoutingReportSender.send!(issue.reload, superadmin)
      ScoutingReportSendJob.perform_now(issue.id)
    end
  end

  def copy(user) = email.follower_email_deliveries.find_by(user: user)
  def link(pattern) = email.follower_email_links.to_a.find { |row| row.url.match?(pattern) }

  it "counts copies, opens, clicks by link, and each organization" do
    copy(maria).update!(status: "delivered")
    copy(sam).update!(status: "bounced")
    FollowerEmailTracking.opened!(copy(maria))
    FollowerEmailTracking.clicked!(copy(lee), link(/guides\.example\.org/))
    FollowerEmailTracking.clicked!(copy(lee), link(/guides\.example\.org/))
    FollowerEmailTracking.clicked!(copy(maria), link(/open\/newsletters\?o=#{pro.id}/))
    sam.update!(scouting_report_stopped_at: Time.current)

    stats = described_class.new(email.reload)
    expect(stats).to have_attributes(sent: 3, delivered: 1, bounced: 1, opened: 2, clicked: 2, stopped: 1)
    expect(stats.percent(stats.opened)).to eq(67)
    expect(stats.links.map { |row| [ row.words, row.clicks, row.people ] })
      .to eq([ [ "guides.example.org/guide", 2, 1 ], [ "Open Newsletters", 1, 1 ], [ "cocoscout.com", 0, 0 ] ])

    rows = stats.organizations.map { |row| [ row.organization.name, row.plan, row.sent, row.opened, row.clicked ] }
    expect(rows).to eq([ [ "Stars & Garters", "Pro", 2, 2, 2 ], [ "The Holly Problem", "Producer", 1, 0, 0 ] ])
  end

  it "counts the organizations that opened a feature from the issue within a week, once each" do
    FollowerEmailTracking.clicked!(copy(maria), link(/open\/newsletters\?o=#{pro.id}/))
    FollowerEmailTracking.clicked!(copy(lee), link(/open\/newsletters\?o=#{pro.id}/))
    FollowerEmailTracking.clicked!(copy(sam), link(/open\/newsletters\?o=#{producer.id}/), at: email.sent_at + 9.days)
    FollowerEmailTracking.clicked!(copy(sam), link(/guides\.example\.org/))

    stats = described_class.new(email.reload)
    expect(stats.feature_organizations).to eq(1)
    expect(stats.features).to eq("Open Newsletters" => 1)
  end
end
