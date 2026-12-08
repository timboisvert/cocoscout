# frozen_string_literal: true

require "rails_helper"

# Newsletters' Metrics page: new followers for a period, how they arrived,
# and the ones who have gone quiet (newsletters plan, step 7).
RSpec.describe "Newsletters metrics", type: :request do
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

  # A Wednesday, at noon in Chicago: the same day there and in UTC.
  around { |example| travel_to(Time.utc(2026, 12, 9, 18)) { example.run } }

  def tiles(doc)
    doc.css("[data-metric-tiles] > div").to_h { |tile| [ tile.css("div")[0].text.squish, tile.css("div")[1].text.squish ] }
  end

  def chosen_period(doc) = doc.at_css("select#metrics-period option[selected]")["value"]

  it "counts the period's new followers by day, and each once by the first way they arrived" do
    follower("a@example.com", kind: "checkout", at: 3.days.ago)
    both = follower("b@example.com", kind: "page", at: 3.days.ago)
    both.follower_sources.create!(kind: "checkout", occurred_at: 1.day.ago)
    follower("c@example.com", at: 10.days.ago)
    follower("old@example.com", kind: "checkout", at: 2.years.ago)
    Follower.for!(org, "nolist@example.com").follower_sources.create!(kind: "checkout", occurred_at: 1.day.ago)

    growth = FollowerGrowth.new(org)
    expect(growth.period).to eq(:last_30_days)
    expect(growth.total).to eq(4)
    expect(growth.joined).to eq(3)
    expect(growth.arrived).to eq([ [ "Bought tickets", 1 ], [ "Signed up themselves", 1 ], [ "Added by you", 1 ] ])
    # Every day of the period through today, the empty ones too.
    expect(growth.daily.keys).to eq(("2026-11-09".to_date.."2026-12-09".to_date).map(&:iso8601))
    expect(growth.daily.select { |_, people| people.positive? }).to eq("2026-11-29" => 1, "2026-12-06" => 2)

    get manage_follower_growth_path
    expect(response).to have_http_status(:ok)
    doc = Nokogiri::HTML(response.body)
    expect(doc.at_css("title").text).to include("Metrics")
    expect(doc.css("span.text-xl").map { |span| span.text.squish }).to include("Metrics")
    expect(response.body).not_to include("How your list is growing")
    expect(chosen_period(doc)).to eq("last_30_days")
    expect(doc.css("select#metrics-period option").map(&:text)).to eq(FinancialSummaryService::PERIOD_LABELS.values)
    expect(doc.at_css("select#metrics-period")["data-action"]).to eq("change->page-frame#choose")
    expect(tiles(doc)).to eq("Following you now" => "4", "Joined" => "3", "Unsubscribed" => "0")
    chart = doc.at_css("[data-growth] [data-controller='line-chart']")
    expect(JSON.parse(chart["data-line-chart-data-value"])).to eq(growth.daily)
    expect(doc.css("[data-arrived] tbody tr").map { |row| row.text.squish }).to eq([ "Bought tickets 1", "Signed up themselves 1", "Added by you 1" ])
    # The chart is the shared one: nothing drawn by hand, no second copy of the numbers.
    expect(doc.css("[data-growth] svg, [data-growth-table], [data-legend]")).to be_empty
    # Linked from Followers, and from the Newsletters home.
    get manage_newsletter_followers_path
    expect(Nokogiri::HTML(response.body).at_css("a[href='#{manage_follower_growth_path}']").text.squish).to start_with("Metrics")
    expect(response.body).not_to include("How it's growing")
    get manage_mailing_lists_path
    expect(Nokogiri::HTML(response.body).at_css("a[href='#{manage_follower_growth_path}']").text.squish).to eq("See metrics")
    expect(response.body).not_to include("How it's growing")
  end

  it "follows the Period select, and falls back to the last 30 days for a period it doesn't know" do
    follower("first@example.com", kind: "checkout", at: Time.utc(2025, 3, 2, 18))
    follower("lastweek@example.com", kind: "signup", at: Time.utc(2026, 12, 2, 18))
    follower("monday@example.com", kind: "course", at: Time.utc(2026, 12, 7, 18))
    follower("today@example.com", kind: "course", at: Time.utc(2026, 12, 9, 17))

    week = FollowerGrowth.new(org, period: "this_week")
    expect(week.joined).to eq(2)
    # From the week's first day (a Sunday) through today, never the days still to come.
    expect(week.daily).to eq("2026-12-06" => 0, "2026-12-07" => 1, "2026-12-08" => 0, "2026-12-09" => 1)
    expect(week.arrived).to eq([ [ "Course sign-ups", 2 ] ])
    expect(FollowerGrowth.new(org, period: :last_week).daily.select { |_, people| people.positive? }).to eq("2026-12-02" => 1)
    expect(FollowerGrowth.new(org, period: "last_year").joined).to eq(1)

    # All time starts the day the first follower joined.
    all = FollowerGrowth.new(org, period: "all_time")
    expect(all.joined).to eq(4)
    expect(all.daily.keys.first).to eq("2025-03-02")
    expect(all.daily.keys.last).to eq("2026-12-09")
    expect(all.daily.size).to eq(("2025-03-02".to_date.."2026-12-09".to_date).count)
    expect(all.daily.values.sum).to eq(4)

    expect(FollowerGrowth.new(org, period: "drop table").period).to eq(:last_30_days)
    expect(FollowerGrowth.new(org, period: nil).period).to eq(:last_30_days)

    get manage_follower_growth_path(period: "this_week")
    doc = Nokogiri::HTML(response.body)
    expect(chosen_period(doc)).to eq("this_week")
    expect(tiles(doc)).to include("Following you now" => "4", "Joined" => "2")
    expect(doc.at_css("[data-metric-tiles]").text).to include("New followers this week")
    expect(doc.at_css("[data-arrived]").text.squish).to include("New followers this week, each counted once by the first way they arrived.", "Course sign-ups 2")

    get manage_follower_growth_path(period: "all_time")
    doc = Nokogiri::HTML(response.body)
    expect(chosen_period(doc)).to eq("all_time")
    expect(tiles(doc)).to include("Joined" => "4")
    expect(JSON.parse(doc.at_css("[data-controller='line-chart']")["data-line-chart-data-value"]).keys.first).to eq("2025-03-02")

    get manage_follower_growth_path(period: "nonsense")
    expect(response).to have_http_status(:ok)
    expect(chosen_period(Nokogiri::HTML(response.body))).to eq("last_30_days")
  end

  it "counts a day as the organization's own, and who unsubscribed in the period and stayed away" do
    # 03:00 UTC on the 9th is still the evening of the 8th in Chicago.
    follower("late@example.com", kind: "checkout", at: Time.utc(2026, 12, 9, 3))
    gone = follower("gone@example.com", kind: "checkout", at: 3.months.ago)
    gone.unsubscribe!
    back = follower("back@example.com", kind: "checkout", at: 3.months.ago)
    back.unsubscribe!
    back.resubscribe!
    long_gone = follower("longgone@example.com", kind: "checkout", at: 2.years.ago)
    long_gone.update!(status: "unsubscribed", unsubscribed_at: 1.year.ago)
    follower("bounced@example.com", kind: "checkout", at: 2.years.ago).update!(status: "bounced")

    Time.use_zone("America/Chicago") do
      growth = FollowerGrowth.new(org, period: "this_week")
      expect(growth.daily).to include("2026-12-08" => 1, "2026-12-09" => 0)
      expect(growth.unsubscribed).to eq(1)
      expect(FollowerGrowth.new(org, period: "all_time").unsubscribed).to eq(2)
      expect(FollowerGrowth.new(org, period: "last_year").unsubscribed).to eq(1)
    end
    Time.use_zone("UTC") { expect(FollowerGrowth.new(org, period: "this_week").daily).to include("2026-12-08" => 0, "2026-12-09" => 1) }
  end

  it "says so when nobody joined in the period, and still shows who is following" do
    follower("old@example.com", kind: "checkout", at: 2.years.ago)

    get manage_follower_growth_path
    doc = Nokogiri::HTML(response.body)
    expect(tiles(doc)).to eq("Following you now" => "1", "Joined" => "0", "Unsubscribed" => "0")
    empty = doc.at_css("[data-growth] [data-empty-state]")
    expect(empty.text.squish).to include("Nobody joined in the last 30 days", "Choose a longer period to look further back.")
    expect(doc.at_css("[data-controller='line-chart']")).to be_nil
    expect(doc.at_css("[data-arrived]")).to be_nil
    expect(doc.at_css("[data-quiet]")).to be_present

    Follower.destroy_all
    get manage_follower_growth_path(period: "all_time")
    doc = Nokogiri::HTML(response.body)
    expect(doc.at_css("[data-growth] [data-empty-state]").text.squish).to include("Nobody has joined yet")
    expect(FollowerGrowth.new(org, period: "all_time").daily).to eq({})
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
