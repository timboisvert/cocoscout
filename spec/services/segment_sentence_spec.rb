# frozen_string_literal: true

require "rails_helper"

# A segment's rule read back as one plain sentence (SegmentSentence).
RSpec.describe SegmentSentence do
  let(:org) { create(:organization, :pro, name: "Stars & Garters") }
  let(:boylesque) { create(:production, organization: org, name: "Boylesque", genre: "variety") }
  let(:today) { Date.new(2026, 12, 7) }

  def sentence(rule) = described_class.new(org, rule, today: today).to_s
  def one(condition) = sentence({ "conditions" => [ condition ] })

  it "says an empty rule is everyone" do
    expect(sentence({})).to eq("Everyone following you.")
  end

  it "writes groups as one sentence, with a date in full words" do
    show = create(:show, production: boylesque, date_and_time: Time.zone.local(2027, 1, 9, 21, 0))
    rule = { "match" => "all", "conditions" => [
      { "type" => "bought", "target" => "genre:variety", "when" => "within", "amount" => 12, "unit" => "months" },
      { "match" => "any", "conditions" => [
        { "type" => "opened", "email" => "any", "when" => "within", "amount" => 60, "unit" => "days" },
        { "type" => "followed", "when" => "within", "amount" => 30, "unit" => "days" } ] },
      { "type" => "no_ticket", "target" => "show:#{show.id}" } ] }

    expect(sentence(rule)).to eq("Bought tickets to a variety or cabaret show in the last 12 months, and either opened an email in the last 60 days " \
                                 "or started following you in the last 30 days, and has no ticket to Boylesque on Saturday, January 9.")
    expect(described_class.new(org, rule, today: today).summary).not_to end_with(".")
  end

  it "joins with or when any may match, with an Oxford comma inside a longer group" do
    rule = { "match" => "any", "conditions" => [
      { "type" => "in_team", "who" => "cast" },
      { "match" => "all", "conditions" => [ { "type" => "used_code", "code" => "any" }, { "type" => "party_at_least", "count" => 4 },
                                             { "type" => "spent_at_least", "dollars" => 1500 } ] } ] }
    expect(sentence(rule)).to eq("Is in your cast; or all of these: used a discount code, bought tickets for a party of 4 or more, and spent at least $1,500 on tickets.")
  end

  it "sets the rules around a group of three or more apart with semicolons, so the commas inside it read as its own" do
    rule = { "match" => "all", "conditions" => [
      { "type" => "bought", "target" => "any", "when" => "ever" },
      { "match" => "any", "conditions" => [ { "type" => "in_team", "who" => "cast" }, { "type" => "used_code", "code" => "any" },
                                             { "type" => "party_at_least", "count" => 4 } ] },
      { "type" => "followed", "when" => "within", "amount" => 30, "unit" => "days" } ] }
    expect(sentence(rule)).to eq("Bought tickets to any show; and either is in your cast, used a discount code, or bought tickets for a party of 4 or more; " \
                                 "and started following you in the last 30 days.")
  end

  it "says the starters the way the list of segments draws them" do
    words = SegmentStarters::ALL.transform_values { |(_, rule)| described_class.new(org, rule).summary }
    expect(words).to eq(
      "everyone" => "Everyone following you",
      "came" => "Bought tickets to any show",
      "regulars" => "Bought tickets to 3 or more shows in the last 12 months",
      "lapsed" => "Bought tickets before, and not in the last 90 days",
      "first_time" => "Bought tickets for the first time in the last 30 days",
      "new" => "Started following you after the last email you sent"
    )
  end

  it "has words for every kind of rule" do
    list = org.mailing_lists.create!(name: "Late shows")
    code = org.ticket_discount_codes.create!(code: "SPRING", kind: "percent", percent: 10)
    email = org.follower_emails.create!(subject: "Burlesque this month", status: "sent", sent_at: 1.day.ago, kind: "newsletter", targets: {})
    regulars = org.segments.create!(name: "Regulars of ours", rule: {})
    contractor = create(:contractor, organization: org, name: "Dan Feltey")

    expect(one("type" => "bought", "target" => "production:#{boylesque.id}")).to eq("Bought tickets to Boylesque.")
    expect(one("type" => "bought", "target" => "contractor:#{contractor.id}", "when" => "before", "date" => "2026-07-01"))
      .to eq("Bought tickets to one of Dan Feltey's shows before July 1, 2026.")
    expect(one("type" => "never_bought", "target" => "any")).to eq("Never bought tickets to any show.")
    expect(one("type" => "never_bought", "target" => "genre:improv", "when" => "within", "amount" => 1, "unit" => "years"))
      .to eq("Did not buy tickets to an improv show in the last year.")
    expect(one("type" => "has_ticket", "target" => "production:#{boylesque.id}")).to eq("Has a ticket to a coming date of Boylesque.")
    expect(one("type" => "times_at_least", "count" => 2, "target" => "production:#{boylesque.id}")).to eq("Bought tickets to 2 or more dates of Boylesque.")
    expect(one("type" => "first_bought", "when" => "after", "date" => "2026-07-01")).to eq("First bought tickets on or after July 1, 2026.")
    expect(one("type" => "last_bought", "when" => "within", "amount" => 2, "unit" => "weeks")).to eq("Last bought tickets in the last 2 weeks.")
    expect(one("type" => "bought_tier", "tier" => "VIP")).to eq("Bought a VIP ticket.")
    expect(one("type" => "used_code", "code" => code.id)).to eq("Used the discount code SPRING.")
    expect(one("type" => "checked_in", "target" => "any", "when" => "within", "amount" => 30, "unit" => "days"))
      .to eq("Was checked in at the door for any show in the last 30 days.")
    expect(one("type" => "not_checked_in", "target" => "production:#{boylesque.id}")).to eq("Had a ticket to Boylesque and was not checked in.")
    expect(one("type" => "registered_course", "target" => "any")).to eq("Registered for a course.")
    expect(one("type" => "followed", "when" => "before", "date" => "2026-01-15")).to eq("Started following you before January 15, 2026.")
    expect(one("type" => "joined_from", "kind" => "upload")).to eq("Joined from a spreadsheet.")
    expect(one("type" => "on_list", "list_id" => list.id)).to eq("Is on the Late shows list.")
    expect(one("type" => "not_on_list", "list_id" => list.id)).to eq("Is not on the Late shows list.")
    expect(one("type" => "sent_email", "email" => email.id)).to eq("Was sent “Burlesque this month”.")
    expect(one("type" => "not_sent_email", "email" => "any", "when" => "within", "amount" => 14, "unit" => "days")).to eq("Was not sent an email in the last 14 days.")
    expect(one("type" => "opened", "email" => email.id)).to eq("Opened “Burlesque this month”.")
    expect(one("type" => "not_opened", "email" => email.id)).to eq("Was sent “Burlesque this month” and did not open it.")
    expect(one("type" => "not_opened", "email" => "any", "when" => "within", "amount" => 60, "unit" => "days"))
      .to eq("Was sent at least one email in the last 60 days and opened none of them.")
    expect(one("type" => "clicked", "email" => "any", "link" => "any")).to eq("Clicked a link in an email.")
    expect(one("type" => "bought_from_email", "email" => email.id)).to eq("Bought tickets from “Burlesque this month”.")
    expect(one("type" => "opened_none_of_last", "count" => 5)).to eq("Was sent at least 5 emails and opened none of the last 5.")
    expect(one("type" => "in_team", "who" => "any")).to eq("Is in your cast, crew, or staff.")
    expect(one("type" => "not_in_team", "who" => "staff")).to eq("Is not on your crew or staff.")
    expect(one("type" => "in_segment", "segment_id" => regulars.id)).to eq("Is in the segment “Regulars of ours”.")
    expect(one("type" => "not_in_segment", "segment_id" => regulars.id)).to eq("Is not in the segment “Regulars of ours”.")
  end

  it "never names another organization's production, list, or segment" do
    other = create(:organization, :pro, name: "Other House")
    theirs = create(:production, organization: other, name: "Their Secret Show")
    their_segment = other.segments.create!(name: "Their people", rule: {})

    expect(one("type" => "bought", "target" => "production:#{theirs.id}")).to eq("Bought tickets to a production that no longer exists.")
    expect(one("type" => "in_segment", "segment_id" => their_segment.id)).to eq("Is in a segment that no longer exists.")
  end
end
