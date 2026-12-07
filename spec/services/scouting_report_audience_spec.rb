# frozen_string_literal: true

require "rails_helper"

# Who an issue of The Scouting Report goes to: owners and managers, picked
# by plan, contracts, and what their organization has used; one email per
# person; never anyone who stopped it, bounced, or has no working address.
RSpec.describe ScoutingReportAudience, :scouting do
  let(:maria) { runner("Maria Okafor") }
  let(:sam) { runner("Sam Reyes") }
  let(:lee) { runner("Lee Park") }
  let!(:pro) { create(:organization, :pro, name: "Stars & Garters", owner: maria) }
  let!(:producer) { create(:organization, name: "The Holly Problem", owner: sam) }

  def audience(targets = {}) = described_class.new(new_issue(targets: targets))
  def names(targets = {}) = audience(targets).readers.map(&:name)

  it "goes to owners and managers, and never to a viewer" do
    create(:organization_role, :manager, user: lee, organization: pro)
    create(:organization_role, user: runner("Val Viewer"), organization: pro)

    expect(names).to eq([ "Lee Park", "Maria Okafor", "Sam Reyes" ])
    expect(names("who" => "owners")).to eq([ "Maria Okafor", "Sam Reyes" ])
    expect(audience.count_words).to eq("3 people")
    expect(audience("who" => "owners", "plan" => "pro").count_words).to eq("1 person")
  end

  it "picks by plan" do
    expect(names("plan" => "pro")).to eq([ "Maria Okafor" ])
    expect(names("plan" => "producer")).to eq([ "Sam Reyes" ])
  end

  it "picks by what an organization has or has not used" do
    production = create(:production, organization: pro)
    create(:show, production: production, date_and_time: 5.days.from_now)
    pro.follower_emails.create!(subject: "Hello", status: "sent", sent_at: 1.day.ago)

    expect(names("upcoming_dates" => "yes")).to eq([ "Maria Okafor" ])
    expect(names("upcoming_dates" => "no")).to eq([ "Sam Reyes" ])
    expect(names("sent_newsletter" => "yes")).to eq([ "Maria Okafor" ])
    expect(names("sent_newsletter" => "no")).to eq([ "Sam Reyes" ])
    expect(names("sold_tickets" => "yes")).to be_empty
    expect(names("sold_tickets" => "no")).to eq([ "Maria Okafor", "Sam Reyes" ])
  end

  it "picks organizations with a live contract" do
    create(:contract, organization: pro, status: "active", contract_start_date: Date.current, contract_end_date: 30.days.from_now.to_date)

    expect(names("contract" => "live")).to eq([ "Maria Okafor" ])
    expect(names("contract" => "contractor")).to be_empty
  end

  it "sends one email per person, written for the organization they own" do
    create(:organization_role, :manager, user: maria, organization: producer)
    second = create(:organization, name: "Second Stage", owner: lee)
    create(:organization_role, :manager, user: sam, organization: second)

    readers = audience.readers.index_by(&:name)
    expect(readers.size).to eq(3)
    expect(readers["Maria Okafor"].organization).to eq(pro)
    expect(readers["Maria Okafor"].owner).to be(true)
    expect(readers["Sam Reyes"].organization).to eq(producer)
  end

  it "writes a manager's copy for the organization that added a date most recently" do
    older = create(:organization, name: "Older House", owner: sam)
    create(:organization_role, :manager, user: lee, organization: older)
    create(:organization_role, :manager, user: lee, organization: pro)
    create(:show, production: create(:production, organization: older), date_and_time: 9.days.from_now, created_at: 20.days.ago)
    create(:show, production: create(:production, organization: pro), date_and_time: 9.days.from_now, created_at: 1.day.ago)

    expect(audience.readers.find { |reader| reader.user == lee }.organization).to eq(pro)
  end

  it "leaves out anyone who stopped it, bounced, or is closing their account, and says how many" do
    create(:organization_role, :manager, user: lee, organization: pro)
    maria.update!(scouting_report_stopped_at: 1.day.ago)
    EmailSuppression.suppress!(sam.email_address, reason: "bounced", source: "mailgun")
    closing = runner("Cam Closing")
    create(:organization, owner: closing)
    closing.update!(deletion_requested_at: Time.current)

    everyone = audience
    expect(everyone.readers.map(&:name)).to eq([ "Lee Park" ])
    expect(everyone.left_out).to eq([ [ "Stopped The Scouting Report", 1 ], [ "Address bounced or marked it as spam", 1 ], [ "No working email address", 1 ] ])
  end

  it "keeps only the choices it knows" do
    expect(described_class.targets_from("who" => "everyone", "plan" => "gold", "sold_tickets" => "maybe", "extra" => "1"))
      .to eq("who" => "all", "plan" => "", "contract" => "", "sold_tickets" => "", "sent_newsletter" => "", "upcoming_dates" => "")
  end
end
