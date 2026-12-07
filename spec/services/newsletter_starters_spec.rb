# frozen_string_literal: true

require "rails_helper"

# The templates that come with CocoScout: the six ways an email could start
# before templates, defined in code and the same for every organization.
RSpec.describe NewsletterStarters do
  let(:org) { create(:organization, name: "Stars & Garters") }

  it "has the six starters, under the names the Templates page uses" do
    starters = described_class.all(org)
    expect(starters.map(&:name)).to eq([ "One show", "Last chance", "Just added", "Thank you for coming", "A plain letter", "Monthly lineup" ])
    expect(starters).to all(be_starter)
    expect(starters.map(&:line)).to all(end_with("."))
    # Every way an email started before templates became one of them.
    expect(FollowerEmailStarts::STARTS.keys.map { |key| described_class::FROM_START.fetch(key) }).to match_array(described_class.keys)
    expect(described_class.find(org, "nothing")).to be_nil
  end

  it "takes its words from the seeded templates, and leaves the date's fill-ins to be written when an email is started" do
    one = described_class.find(org, "one_show")
    expect(one.subject).to eq("{{show_title}}: {{show_date}}")
    expect(one.blocks.map { |block| block["type"] }).to eq(%w[text show])
    expect(one.blocks.first["html"]).to include("Hi {{first_name}},", "{{show_title}} is {{show_date}} at {{show_time}}", "Stars &amp; Garters")
    expect(one.blocks.last).to include("show_id" => nil, "pick" => "upcoming")
    expect(one.wants).to eq("upcoming")
    expect(one.fills_itself?).to be(false)
  end

  it "makes Monthly lineup a template that fills itself: the month, a marked spot, and a rule in place of fixed shows" do
    lineup = described_class.find(org, "monthly_lineup")
    expect(lineup.subject).to eq("{{month}} at Stars & Garters")
    expect(lineup.blocks.map { |block| block["type"] }).to eq(%w[heading text shows])
    expect(lineup.blocks[0]["text"]).to eq("{{month}} at Stars & Garters")
    expect(lineup.blocks[1]).to include("spot" => true, "html" => "")
    expect(lineup.blocks[2]).to include("layout" => "three", "show_ids" => [])
    expect(lineup.blocks[2]["rule"]).to include("which" => "upcoming", "days" => 30, "skip_sold_out" => true, "skip_not_on_sale" => true, "limit" => 12)
    expect(lineup).to be_fills_itself.and be_month.and be_marked_spots
    expect(lineup.wants).to be_nil

    # With a ticket page, its last block is a button to it.
    TicketingProfile.for(org).update!(enabled: true, slug: "starsandgarters")
    button = described_class.find(org, "monthly_lineup").blocks.last
    expect(button).to include("type" => "button", "label" => "See everything coming up")
    expect(button["url"]).to end_with("/tickets/starsandgarters")
  end

  it "sends Thank you for coming to the people who bought tickets to a date that has happened" do
    thanks = described_class.find(org, "thank_you")
    expect(thanks.settings).to eq("wants" => "recent", "audience" => "bought")
    expect(thanks.wants).to eq("recent")
    expect(thanks.blocks.last["rule"]).to include("which" => "upcoming", "days" => 60)
    expect(thanks).to be_fills_itself
  end
end
