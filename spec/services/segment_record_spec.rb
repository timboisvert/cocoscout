# frozen_string_literal: true

require "rails_helper"

# A segment's daily record: who joined and who left (SegmentRecord), kept by
# SegmentDailyRecordJob.
RSpec.describe SegmentRecord do
  let(:org) { create(:organization, :pro, name: "Stars & Garters") }
  let(:main) { MailingList.main_for!(org) }
  let(:segment) { org.segments.create!(name: "Buyers", rule: { "conditions" => [ { "type" => "bought", "target" => "any" } ] }) }
  let(:today) { Date.current }

  def buyer(email)
    follower = Follower.for!(org, email)
    main.mailing_list_memberships.create!(follower: follower)
    follower.follower_sources.create!(kind: "checkout", occurred_at: 1.day.ago)
    follower
  end

  it "starts with everyone in it and nobody counted as joining, then notes who joins and leaves each day" do
    ann = buyer("ann@example.com")
    bob = buyer("bob@example.com")
    segment.update_column(:rule_changed_at, 5.days.ago)

    described_class.take!(segment, day: today - 2)
    first = segment.segment_days.find_by!(day: today - 2)
    expect([ first.size, first.joined_count, first.left_count ]).to eq([ 2, 0, 0 ])
    expect(segment.segment_members.pluck(:since).uniq).to eq([ today - 5 ])
    expect(described_class.change(segment)).to be_nil
    expect(described_class.since(segment, [ ann.id ])).to eq({})

    cy = buyer("cy@example.com")
    bob.follower_sources.delete_all
    described_class.take!(segment, day: today - 1)
    second = segment.segment_days.find_by!(day: today - 1)
    expect([ second.size, second.joined_count, second.left_count ]).to eq([ 2, 1, 1 ])
    expect(segment.segment_members.pluck(:follower_id)).to match_array([ ann.id, cy.id ])
    expect(described_class.since(segment, [ ann.id, cy.id ])).to eq(ann.id => today - 5, cy.id => today - 1)

    change = described_class.change(segment)
    expect([ change.joined, change.left, change.net, change.words, change.since, change.whole_window ]).to eq([ 1, 1, 0, "No change", today - 2, false ])
  end

  it "adds to the day when it is counted twice" do
    buyer("ann@example.com")
    described_class.take!(segment, day: today - 1)
    buyer("bob@example.com")
    described_class.take!(segment, day: today)
    buyer("cy@example.com")
    described_class.take!(segment, day: today)

    day = segment.segment_days.find_by!(day: today)
    expect([ day.size, day.joined_count, day.left_count ]).to eq([ 3, 2, 0 ])
    expect(described_class.change(segment).words).to eq("2 more")
  end

  it "starts again when the rule changes, and keeps going when only the name does" do
    buyer("ann@example.com")
    described_class.take!(segment, day: today - 1)
    described_class.take!(segment, day: today)

    segment.update!(name: "Ticket buyers")
    expect(segment.segment_days.count).to eq(2)

    segment.update!(rule: { "conditions" => [ { "type" => "times_at_least", "count" => 2 } ] })
    expect(segment.segment_days.count).to eq(0)
    expect(segment.segment_members.count).to eq(0)
    expect(segment.rule_changed_at).to be_within(5.seconds).of(Time.current)
  end

  it "is kept by the daily job for every segment, and a segment that fails doesn't stop the rest" do
    buyer("ann@example.com")
    segment
    allow(described_class).to receive(:take!).and_call_original
    allow(described_class).to receive(:take!).with(org.segments.find_by!(starter_key: "came")).and_raise("boom")

    SegmentDailyRecordJob.perform_now

    expect(segment.segment_days.pluck(:size)).to eq([ 1 ])
    expect(org.segments.find_by!(starter_key: "everyone").segment_days.pluck(:size)).to eq([ 1 ])
    expect(org.segments.find_by!(starter_key: "came").segment_days.count).to eq(0)
  end

  it "goes when the segment is removed, and a person never does" do
    ann = buyer("ann@example.com")
    described_class.take!(segment)
    segment.destroy!

    expect(SegmentMember.count).to eq(0)
    expect(SegmentDay.count).to eq(0)
    expect(Follower.exists?(ann.id)).to be(true)
  end
end
