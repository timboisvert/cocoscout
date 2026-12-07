# frozen_string_literal: true

require "rails_helper"

# Followers over time by where they came from, and the ones who have gone
# quiet (newsletters plan, step 7).
RSpec.describe "How a list is growing", type: :request do
  let(:password) { "Password123!" }
  let(:owner) { create(:user, password: password) }
  let!(:owner_person) { create(:person, user: owner, name: "Tim Owner").tap { |p| owner.update!(default_person: p) } }
  let!(:org) { create(:organization, :pro, name: "Stars & Garters", owner: owner) }
  let!(:role) { create(:organization_role, :manager, user: owner, organization: org) }
  let(:main) { MailingList.main_for!(org) }

  def follower(email, kind: nil, at: Time.current, name: nil)
    Follower.for!(org, email, name: name).tap do |f|
      f.update_columns(created_at: at)
      main.mailing_list_memberships.create!(follower: f)
      f.follower_sources.create!(kind: kind, occurred_at: at) if kind
    end
  end

  def sent_email(at)
    org.follower_emails.create!(subject: "Sent #{at.to_date}", status: "sent", sent_at: at, blocks: [ { "id" => "a", "type" => "heading", "text" => "Hi" } ])
  end

  before do
    post handle_signin_path, params: { email_address: owner.email_address, password: password }
    post set_organization_path(id: org.id)
  end

  it "counts each follower once, in the month they joined, by the first way they arrived" do
    follower("a@example.com", kind: "checkout", at: 2.months.ago)
    both = follower("b@example.com", kind: "page", at: 2.months.ago)
    both.follower_sources.create!(kind: "checkout", occurred_at: 1.day.ago)
    follower("c@example.com", at: 1.month.ago)
    follower("old@example.com", kind: "checkout", at: 2.years.ago)
    Follower.for!(org, "nolist@example.com").follower_sources.create!(kind: "checkout", occurred_at: 1.day.ago)

    growth = FollowerGrowth.new(org)
    expect(growth.total).to eq(4)
    expect(growth.joined).to eq(3)
    expect(growth.groups_used).to eq(%w[tickets signup hand])
    month = growth.months.find { |row| row[:month] == 2.months.ago.to_date.beginning_of_month }
    expect(month[:counts]).to include("tickets" => 1, "signup" => 1, "hand" => 0)

    get manage_follower_growth_path
    expect(response).to have_http_status(:ok)
    doc = Nokogiri::HTML(response.body)
    expect(doc.at_css("[data-legend]").text.squish).to eq("Bought tickets Signed up themselves Added by you")
    expect(doc.css("[data-growth] svg path title").map(&:text)).to include(a_string_matching(/Bought tickets: 1 of 2/))
    expect(doc.css("[data-growth-table] tbody tr").size).to eq(12)
    # Linked from Followers, and from the home's small chart of new followers.
    get manage_newsletter_followers_path
    actions = Nokogiri::HTML(response.body).at_css("[data-follower-actions]")
    expect(actions.at_css("a[href='#{manage_follower_growth_path}']").text.squish).to include("How it's growing")
    get manage_mailing_lists_path
    expect(Nokogiri::HTML(response.body).at_css("[data-home-new-followers] a[href='#{manage_follower_growth_path}']").text).to eq("How it's growing")
  end

  it "lists who hasn't opened in six months, only from emails whose opens were counted, and leaves them out when asked" do
    quiet = follower("quiet@example.com", name: "Quiet Quinn")
    reader = follower("reader@example.com", name: "Reader Rae")
    newcomer = follower("new@example.com", name: "New Nell")
    emails = [ 3.months.ago, 2.months.ago, 1.month.ago ].map { |at| sent_email(at) }
    emails.each do |email|
      email.follower_email_deliveries.create!(follower: quiet, email: quiet.email, status: "delivered", sent_at: email.sent_at)
      email.follower_email_deliveries.create!(follower: reader, email: reader.email, status: "delivered", sent_at: email.sent_at, opened_at: email.sent_at + 1.hour)
    end
    emails.last.follower_email_deliveries.create!(follower: newcomer, email: newcomer.email, status: "delivered", sent_at: 1.month.ago)

    expect(FollowerGrowth.new(org).quiet.pluck(:email)).to eq([ "quiet@example.com" ])
    get manage_follower_growth_path
    quiet_text = Nokogiri::HTML(response.body).at_css("[data-quiet]").text
    expect(quiet_text).to include("Quiet Quinn", "Opens are approximate")
    expect(quiet_text).not_to include("Reader Rae")

    draft = org.follower_emails.create!(subject: "Next", blocks: [ { "id" => "a", "type" => "heading", "text" => "Hi" } ],
                                        targets: { "list_ids" => [ main.id ], "exclude_quiet" => true })
    expect(draft.audience.recipients.pluck(:email)).to contain_exactly("reader@example.com", "new@example.com")
    expect(draft.audience.left_out_rows).to eq([ [ "Hasn't opened an email in six months", 1 ] ])

    # An email nobody was seen to open says nothing: its opens weren't counted.
    FollowerEmailDelivery.update_all(opened_at: nil)
    expect(FollowerGrowth.new(org).quiet).to be_empty
  end
end
