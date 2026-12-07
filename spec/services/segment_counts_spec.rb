# frozen_string_literal: true

require "rails_helper"

# The numbers beside a rule (SegmentCounts).
RSpec.describe SegmentCounts do
  let(:org) { create(:organization, :pro, name: "Stars & Garters") }
  let(:main) { MailingList.main_for!(org) }

  def follower(email, bought: false, status: "subscribed", created_at: 1.year.ago)
    follower = Follower.for!(org, email)
    main.mailing_list_memberships.create!(follower: follower)
    follower.update_columns(status: status, created_at: created_at)
    follower.follower_sources.create!(kind: "checkout", occurred_at: 1.week.ago) if bought
    follower
  end

  before do
    follower("ann@example.com", bought: true)
    follower("bob@example.com", bought: true, created_at: 2.days.ago)
    follower("cy@example.com", bought: true, status: "unsubscribed")
    follower("dee@example.com", created_at: 2.days.ago)
    follower("eve@example.com")
  end

  it "counts the whole rule, who can be emailed, each part, and what is left after each part in turn" do
    rule = { "match" => "all", "conditions" => [
      { "type" => "bought", "target" => "any" },
      { "match" => "any", "conditions" => [ { "type" => "followed", "when" => "within", "amount" => 30, "unit" => "days" },
                                            { "type" => "joined_from", "kind" => "upload" } ] } ] }
    counts = described_class.new(org, rule)

    expect(counts.following).to eq(5)
    expect(counts.total).to eq(1)
    expect(counts.by_part).to eq("0" => 3, "1" => 2, "1.0" => 2, "1.1" => 0)
    expect(counts.steps.map { |step| step.values_at(:own, :left) }).to eq([ [ 3, 3 ], [ 2, 1 ] ])
    expect(counts.steps.first[:label]).to eq("Bought tickets to any show")
    expect(counts.sentence).to eq("Bought tickets to any show, and either started following you in the last 30 days or joined from a spreadsheet.")
  end

  it "counts who can be emailed apart from who matches, and adds up when any may match" do
    counts = described_class.new(org, { "match" => "any", "conditions" => [ { "type" => "bought", "target" => "any" },
                                                                              { "type" => "followed", "when" => "within", "amount" => 30, "unit" => "days" } ] })
    expect(counts.total).to eq(4)
    expect(counts.emailable).to eq(3)
    expect(counts.steps.map { |step| step[:left] }).to eq([ 3, 4 ])
  end
end
