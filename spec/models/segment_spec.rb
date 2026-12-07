# frozen_string_literal: true

require "rails_helper"

RSpec.describe Segment do
  let(:org) { create(:organization, :pro, name: "Stars & Garters") }

  it "keeps a rule saved before groups, and reads it as a tree" do
    segment = org.segments.new(name: "Regulars of ours")
    segment.rule = { "match" => "any", "conditions" => [ { "type" => "times_at_least", "count" => "3" }, { "type" => "bought", "target" => "any" } ] }
    segment.save!(validate: false)

    expect(segment.match_any?).to be(true)
    expect(segment.conditions.map { |c| c["type"] }).to eq(%w[times_at_least bought])
    expect(segment.summary).to eq("Bought tickets to 3 or more shows, or bought tickets to any show")
    expect(segment.sentence).to end_with("any show.")
  end

  it "allows an empty rule, which is everyone" do
    expect(org.segments.create!(name: "All of them", rule: {}).summary).to eq("Everyone following you")
  end

  it "refuses a rule with a box left empty, or one that names another organization's things" do
    other = create(:organization, :pro)
    theirs = create(:production, organization: other)

    unfinished = org.segments.new(name: "Half done", rule: { "conditions" => [ { "type" => "bought", "target" => "production:" } ] })
    expect(unfinished).not_to be_valid
    expect(unfinished.errors.full_messages.to_sentence).to include("not finished")

    expect(org.segments.new(name: "Theirs", rule: { "conditions" => [ { "type" => "bought", "target" => "production:#{theirs.id}" } ] })).not_to be_valid
    expect(org.segments.new(name: "No date", rule: { "conditions" => [ { "type" => "followed", "when" => "before" } ] })).not_to be_valid
  end

  it "refuses a segment that would contain itself, directly or in a loop" do
    a = org.segments.create!(name: "A", rule: { "conditions" => [ { "type" => "bought", "target" => "any" } ] })
    b = org.segments.create!(name: "B", rule: { "conditions" => [ { "type" => "in_segment", "segment_id" => a.id } ] })

    a.rule = { "conditions" => [ { "type" => "in_segment", "segment_id" => a.id } ] }
    expect(a).not_to be_valid
    a.rule = { "conditions" => [ { "match" => "any", "conditions" => [ { "type" => "not_in_segment", "segment_id" => b.id } ] } ] }
    expect(a).not_to be_valid
    expect(a.errors.full_messages.to_sentence).to include("cannot contain itself")
  end

  it "duplicates with the same rule and a name of its own, never as a starter" do
    starter = org.segments.find_by!(starter_key: "regulars")
    copy = starter.duplicate!
    again = starter.duplicate!

    expect([ copy.name, again.name ]).to eq([ "Regulars copy", "Regulars copy 2" ])
    expect(copy.starter?).to be(false)
    expect(copy.tree).to eq(starter.tree)
  end

  it "finds the emails that were sent to it" do
    segment = org.segments.create!(name: "Buyers", rule: {})
    sent = org.follower_emails.create!(subject: "To buyers", status: "sent", sent_at: 1.day.ago, kind: "newsletter", targets: { "segment_ids" => [ segment.id ] })
    org.follower_emails.create!(subject: "To others", status: "sent", sent_at: 1.day.ago, kind: "newsletter", targets: { "segment_ids" => [ segment.id + 1 ] })
    org.follower_emails.create!(subject: "A draft", status: "draft", kind: "newsletter", targets: { "segment_ids" => [ segment.id ] })

    expect(segment.emails.to_a).to eq([ sent ])
    segment.destroy!
    expect(sent.reload.subject).to eq("To buyers")
  end
end
