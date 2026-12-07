# frozen_string_literal: true

require "rails_helper"

# The numbers behind the Newsletters redesign's pages (Tim, 2026-12-07):
# where followers joined (FollowerPlaces), the home's numbers
# (NewsletterHome), a sent email's clicks drawn on the email
# (FollowerEmailClickMap), and the history of email credits
# (EmailCreditsHistory).
RSpec.describe "The numbers on the Newsletters pages" do
  let(:owner) { create(:user) }
  let!(:owner_person) { create(:person, user: owner, name: "Ronnie Vale").tap { |person| owner.update!(default_person: person) } }
  let!(:org) do
    create(:organization, :pro, name: "Stars & Garters", owner: owner, newsletter_reply_to: "box@starsandgarters.example",
                                email_mailing_address: "1 Main St, Chicago, IL 60601")
  end
  let(:main) { MailingList.main_for!(org) }

  def follower(address, kind: nil, at: Time.current, name: nil)
    Follower.for!(org, address, name: name).tap do |one|
      one.update_columns(created_at: at)
      main.mailing_list_memberships.create!(follower: one)
      one.follower_sources.create!(kind: kind, occurred_at: at) if kind
    end
  end

  # A sent email with one copy per follower: the first `opened` of them
  # opened it, and the first `clicked` clicked its first link.
  def sent(subject, at:, to:, opened: 0, clicked: 0, blocks: nil, paid: 0)
    blocks ||= [ { "id" => "t", "type" => "text", "html" => %(<div>Hi. <a href="https://example.com/news">Read our news</a></div>) } ]
    email = org.follower_emails.create!(subject: subject, blocks: blocks, targets: { "list_ids" => [ main.id ] }, created_by: owner, status: "sent",
                                        sent_at: at, sent_by: owner, recipient_count: to.size, paid_emails_used: paid)
    link = email.follower_email_links.create!(url: "https://example.com/news", position: 0)
    to.each_with_index do |one, index|
      copy = email.follower_email_deliveries.create!(follower: one, email: one.email, status: "delivered", sent_at: at, delivered_at: at,
                                                     opened_at: (at + 1.hour if index < opened))
      FollowerEmailTracking.clicked!(copy, link) if index < clicked
    end
    email
  end

  describe FollowerPlaces do
    it "counts each follower once, in the first place they joined, and only people following now" do
      follower("a@example.com", kind: "checkout", at: 40.days.ago)
      both = follower("b@example.com", kind: "signup", at: 20.days.ago)
      both.follower_sources.create!(kind: "checkout", occurred_at: 1.day.ago)
      follower("c@example.com", kind: "paste", at: 3.days.ago)
      follower("d@example.com", at: 2.days.ago) # no source kept: added by hand
      follower("e@example.com", kind: "upload", at: 2.days.ago)
      follower("gone@example.com", kind: "checkout", at: 2.days.ago).unsubscribe!
      Follower.for!(org, "nolist@example.com").follower_sources.create!(kind: "checkout", occurred_at: 1.day.ago)

      places = described_class.new(org)
      expect(places.following.count).to eq(5)
      expect(places.counts).to eq("hand" => 2, "checkout" => 1, "signup" => 1, "upload" => 1)
      expect(places.counts.keys.first).to eq("hand")
      expect(places.joined_at("hand").pluck(:email)).to contain_exactly("c@example.com", "d@example.com")
      expect(places.joined_at("signup").pluck(:email)).to eq([ "b@example.com" ])
      expect(places.joined_at("nowhere").count).to eq(5)
    end

    it "writes where a set of followers joined as one full sentence" do
      places = described_class.new(org)
      expect(places.story(places.following, "following you")).to be_nil
      follower("a@example.com", kind: "manual")
      expect(places.story(places.following, "following you")).to eq("The one person following you was added by hand.")
      follower("b@example.com", kind: "checkout")
      follower("c@example.com", kind: "checkout")
      places = described_class.new(org)
      expect(places.story(places.following, "following you")).to eq("Of the 3 people following you, 2 joined at your checkout and 1 was added by hand.")
      only = places.following.where(email: %w[b@example.com c@example.com])
      expect(places.story(only, "who joined in the last 30 days")).to eq("All 2 people who joined in the last 30 days joined at your checkout.")
    end
  end

  describe NewsletterHome do
    it "has nothing about emails before the first is sent" do
      follower("a@example.com", kind: "checkout", at: 3.days.ago)
      home = described_class.new(org)
      expect(home.any_sent?).to be(false)
      expect([ home.following, home.new_count, home.sent_count, home.open_rate ]).to eq([ 1, 1, 0, nil ])
      expect(home.following_story).to eq("The one person following you joined at your checkout.")
    end

    it "counts what was sent in the last 90 days the way each email's report does" do
      people = 4.times.map { |i| follower("p#{i}@example.com", kind: "checkout", at: (i.zero? ? 3.days.ago : 60.days.ago)) }
      sent("Too old", at: 100.days.ago, to: people, opened: 4)
      sent("Earlier", at: 20.days.ago, to: people, opened: 2, clicked: 1)
      latest = sent("Latest", at: 2.days.ago, to: people.first(2), opened: 2, clicked: 2)
      # One sent before opens were counted says nothing about who read it.
      sent("Uncounted", at: 30.days.ago, to: people, opened: 0)

      home = described_class.new(org)
      expect(home.any_sent?).to be(true)
      expect([ home.following, home.new_count ]).to eq([ 4, 1 ])
      expect([ home.sent_count, home.copies ]).to eq([ 3, 10 ])
      expect(home.open_rate).to eq(75.0)  # the average of 50% and 100%
      expect(home.click_rate).to eq(62.5) # the average of 25% and 100%
      expect(home.latest).to eq(latest)
      expect(home.latest_report.open_rate).to eq(100.0)
      expect(home.latest_top_link.url).to eq("https://example.com/news")
      expect(home.recent_rows.map { |row| row[:email].subject }).to eq(%w[Latest Earlier Uncounted Too\ old])
      expect(home.weeks.size).to eq(8)
      expect(home.weeks.sum { |week| week[:count] }).to eq(1)
      expect(home.new_story).to eq("The one person who joined in the last 30 days joined at your checkout.")
    end
  end

  describe FollowerEmailClickMap do
    let(:reader) { follower("maria@example.com", name: "Maria Okafor") }

    it "draws each link's clicks beside it on the email, and lists the links the drawing doesn't have" do
      email = sent("News", at: 1.day.ago, to: [ reader ], opened: 1, clicked: 1)
      gone = email.follower_email_links.create!(url: "https://example.com/old-date", position: 1, clicks_count: 3)

      map = described_class.new(email)
      drawn = Nokogiri::HTML(map.html)
      news = drawn.at_css("a[href='https://example.com/news']")
      expect(news.next_element.text).to eq("1 click")
      expect(drawn.at_css("head base")["target"]).to eq("_blank")
      expect(map.places.map { |place| [ place.label, place.clicks, place.drawn ] })
        .to include([ "example.com/old-date", 3, false ], [ "Read our news", 1, true ])
      expect(map.undrawn.map(&:link)).to eq([ gone ])
      expect(map.any_clicks?).to be(true)
    end

    it "shortens an address, and names the show a ticket link sells" do
      expect(described_class.short_url("https://www.example.com/news/?utm_campaign=fe-1")).to eq("example.com/news")
      profile = TicketingProfile.for(org).tap { |one| one.update!(enabled: true, slug: "starsandgarters") }
      show = create(:show, production: create(:production, organization: org, name: "Boylesque"), date_and_time: 5.days.from_now)
      listing = TicketListing.create!(show: show, status: "on_sale")
      expect(described_class.show_for("https://cocoscout.com/tickets/#{profile.slug}/#{listing.slug}?utm_campaign=fe-1")).to eq(show)
      expect(described_class.show_for("https://example.com/tickets")).to be_nil
      expect(described_class.show_name(show)).to eq("Boylesque")
    end
  end

  describe EmailCreditsHistory do
    let(:people) { 3.times.map { |i| follower("p#{i}@example.com") } }

    # A day in the middle of a month, so "40 days ago" and "39 days ago" share one.
    around { |example| travel_to(Time.zone.local(2026, 12, 7, 12)) { example.run } }

    it "lists what added and used email credits, with the bought ones left after each" do
      first = sent("First", at: 30.days.ago, to: people)
      pack = org.follower_email_blocks.create!(bought_by: owner, emails: 1_000, price_cents: 500).tap { |block| block.update_columns(created_at: 20.days.ago) }
      second = sent("Second", at: 10.days.ago, to: people, paid: 2)
      refunded = org.follower_email_blocks.create!(bought_by: owner, emails: 2_000, price_cents: 1_000)
      refunded.update_columns(created_at: 5.days.ago, refunded_at: 4.days.ago)
      org.follower_emails.create!(subject: "A draft", blocks: [])

      history = described_class.new(org)
      expect(history.bought_any?).to be(true)
      expect(history.lines.map { |line| [ line.kind, line.change, line.included, line.bought, line.bought_after ] }).to eq([
        [ :refunded, -2_000, nil, 2_000, 998 ],
        [ :bought, 2_000, nil, 2_000, 2_998 ],
        [ :sent, -3, 1, 2, 998 ],
        [ :bought, 1_000, nil, 1_000, 1_000 ],
        [ :sent, -3, 3, 0, 0 ]
      ])
      expect(history.lines.map { |line| line.email || line.block }).to eq([ refunded, refunded, second, pack, first ])
      expect(history.lines("sent").map(&:kind)).to eq(%i[sent sent])
      expect(history.lines("bought").map(&:kind)).to eq(%i[refunded bought bought])
      # The last balance is what the allowance says is left of what was bought.
      expect(history.lines.first.bought_after).to eq(FollowerEmailAllowance.new(org).paid_left)
      expect(history.months.sum { |row| row[:count] }).to eq(6)
      expect(history.months.last[:month]).to eq(Date.current.beginning_of_month)
    end

    it "has no balance to show for an organization that never bought any" do
      sent("First", at: 3.days.ago, to: people)
      history = described_class.new(org)
      expect(history.bought_any?).to be(false)
      expect(history.lines.sole).to have_attributes(kind: :sent, change: -3, included: 3, bought: 0)
    end

    it "counts welcome emails by month, and leaves the balance out where the day a bought credit was used isn't kept" do
      org.follower_email_blocks.create!(bought_by: owner, emails: 1_000, price_cents: 500).update_columns(created_at: 50.days.ago)
      before = sent("Before", at: 45.days.ago, to: people, paid: 1)
      welcome = FollowerWelcome.email_for(org, created_by: owner)
      [ 40.days.ago, 39.days.ago, 9.days.ago ].each_with_index do |at, index|
        welcome.follower_email_deliveries.create!(follower: people[index], email: people[index].email, status: "delivered", created_at: at, sent_at: at)
      end
      welcome.update_columns(recipient_count: 3, paid_emails_used: 2, sent_at: 40.days.ago)
      between = sent("Between", at: 20.days.ago, to: people, paid: 3)
      after = sent("After", at: 2.days.ago, to: people, paid: 3)

      lines = described_class.new(org).lines
      expect(lines.map { |line| [ line.kind, line.email == welcome ? "welcome" : line.email&.subject, line.change, line.bought_after ] }).to eq([
        [ :sent, "After", -3, 991 ],
        [ :welcome, "welcome", -1, 994 ],
        [ :sent, "Between", -3, nil ],
        [ :welcome, "welcome", -2, nil ],
        [ :sent, "Before", -3, 999 ],
        [ :bought, nil, 1_000, 1_000 ]
      ])
      expect(lines.select(&:welcome?).map(&:included)).to eq([ nil, nil ])
      expect(lines.first.bought_after).to eq(FollowerEmailAllowance.new(org).paid_left)
      expect([ before, between, after ].map { |email| lines.find { |line| line.email == email }.bought }).to eq([ 1, 3, 3 ])

      # With every welcome email included in the plan, each line has its balance.
      welcome.update_columns(paid_emails_used: 0)
      lines = described_class.new(org).lines
      expect(lines.map(&:bought_after)).to eq([ 993, 996, 996, 999, 999, 1_000 ])
      expect(lines.select(&:welcome?).map { |line| [ line.included, line.bought ] }).to eq([ [ 1, 0 ], [ 2, 0 ] ])
    end
  end
end
