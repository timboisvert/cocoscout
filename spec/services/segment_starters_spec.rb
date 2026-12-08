# frozen_string_literal: true

require "rails_helper"

# The segments every organization starts with (SegmentStarters).
RSpec.describe SegmentStarters do
  let(:org) { create(:organization, :pro, name: "Stars & Garters") }

  it "gives a new organization the six starters, as ordinary segments" do
    expect(org.segments.starters.pluck(:starter_key)).to match_array(%w[everyone came regulars lapsed first_time new])
    expect(org.segments.pluck(:name)).to match_array([ "Everyone", "Came to a show", "Regulars", "Hasn't been back", "First time lately", "New since your last email" ])
    expect(org.segment_starters_at).to be_present
    expect(org.segments.all?(&:valid?)).to be(true)
  end

  it "is safe to run twice, and never brings back one that was removed by itself" do
    org.segments.find_by!(starter_key: "regulars").destroy!
    expect { described_class.ensure!(org) }.not_to(change { org.segments.count })
    expect { described_class.make_for_ids!([ org.id ]) }.not_to(change { org.segments.count })
  end

  it "makes them for organizations that were never given any, by id" do
    Segment.where(organization_id: org.id).delete_all
    org.update_column(:segment_starters_at, nil)

    described_class.make_for_ids!([ org.id ])
    described_class.make_for_ids!([ org.id ])

    expect(org.segments.starters.count).to eq(6)
    expect(org.reload.segment_starters_at).to be_present
  end

  it "puts back the ones that were removed, and leaves a changed one as it is" do
    org.segments.find_by!(starter_key: "regulars").destroy!
    changed = org.segments.find_by!(starter_key: "came")
    changed.update!(name: "Our buyers", rule: { "conditions" => [ { "type" => "times_at_least", "count" => 2 } ] })

    expect(described_class.missing(org)).to eq(%w[regulars])
    expect(described_class.restore!(org)).to eq(%w[regulars])
    expect(org.segments.starters.count).to eq(6)
    expect(changed.reload.name).to eq("Our buyers")
    expect(changed.rule["conditions"].first["type"]).to eq("times_at_least")
    expect(described_class.restore!(org)).to eq([])
  end

  it "picks the same people the ready-made choices did" do
    main = MailingList.main_for!(org)
    buyer = Follower.for!(org, "buyer@example.com")
    lapsed = Follower.for!(org, "lapsed@example.com")
    fresh = Follower.for!(org, "fresh@example.com")
    [ buyer, lapsed, fresh ].each { |follower| main.mailing_list_memberships.create!(follower: follower) }
    [ buyer, lapsed ].each { |follower| follower.update_column(:created_at, 1.year.ago) }
    buyer.follower_sources.create!(kind: "checkout", occurred_at: 1.week.ago)
    lapsed.follower_sources.create!(kind: "checkout", occurred_at: 5.months.ago)
    org.follower_emails.create!(subject: "Earlier", status: "sent", sent_at: 1.month.ago, kind: "newsletter", targets: {})
    draft = org.follower_emails.create!(subject: "Next", status: "draft", kind: "newsletter", targets: { "ready" => FollowerAudience::READY.keys })

    FollowerAudience::READY.each_key do |key|
      ready = draft.audience.parts.find { |name, _| name == FollowerAudience::READY[key].first }.last
      expect(described_class.for_ready(org, key).followers.pluck(:id)).to match_array(ready), key
    end
  end
end
