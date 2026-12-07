# frozen_string_literal: true

require "rails_helper"

# Segments pick followers on a list by what they did (SegmentQuery). Every
# kind of rule is tried with someone it picks and someone it doesn't, and
# against another organization's people and things.
RSpec.describe SegmentQuery do
  let(:org) { create(:organization, :pro, name: "Stars & Garters") }
  let(:main) { MailingList.main_for!(org) }
  let(:in_house) { create(:production, organization: org, name: "Laugh-Along", production_type: "in_house", genre: "variety") }
  let(:dans) { create(:production, organization: org, name: "Comedy Hour", production_type: "third_party", genre: "improv") }
  let(:dan_list) { org.mailing_lists.create!(name: "Dan Feltey's shows").tap { |l| l.mailing_list_productions.create!(production: dans) } }

  let(:other) { create(:organization, :pro, name: "Other House") }
  let(:other_main) { MailingList.main_for!(other) }
  let(:other_production) { create(:production, organization: other, name: "Elsewhere", genre: "variety") }

  def follow(email, organization: org, list: nil, created_at: nil)
    follower = Follower.for!(organization, email)
    (list || MailingList.main_for!(organization)).mailing_list_memberships.create!(follower: follower)
    follower.update_column(:created_at, created_at) if created_at
    follower
  end

  def show_for(production, at)
    create(:show, production: production, date_and_time: at)
  end

  # A paid order for one date with its tickets, recorded on the follower
  # the way checkout records it (FollowTicketBuyerJob).
  def buy(follower, show, at: 1.week.ago, tickets: 1, tier: "General", total: 2_000, code: nil, checked_in: false, status: "valid", record: true)
    organization = show.production.organization
    listing = TicketListing.find_by(show: show) || TicketListing.create!(show: show, status: "on_sale")
    order = TicketOrder.create!(organization: organization, ticket_listing: listing, status: "paid", channel: "online", money_path: "cocoscout",
                                fee_mode: "buyer", buyer_email: follower.email, buyer_name: "X", total_cents: total, paid_at: at,
                                ticket_discount_code: code)
    ticket_tier = listing.ticket_tiers.find_by(name: tier) || create(:ticket_tier, ticket_listing: listing, name: tier)
    tickets.times do
      create(:ticket, ticket_order: order, ticket_listing: listing, ticket_tier: ticket_tier,
                      status: checked_in ? "checked_in" : status, checked_in_at: (at + 1.hour if checked_in))
    end
    follower.follower_sources.create!(kind: "checkout", production: show.production, show: show, ticket_order: order, occurred_at: at) if record
    order
  end

  def email_to(organization = org, subject: "News", sent_at: 2.days.ago)
    organization.follower_emails.create!(subject: subject, status: "sent", sent_at: sent_at, kind: "newsletter", targets: {})
  end

  def copy(email, follower, opened: false, clicked: false, status: "delivered")
    email.follower_email_deliveries.create!(follower: follower, email: follower.email, status: status, sent_at: email.sent_at,
                                            opened_at: (email.sent_at + 1.hour if opened || clicked), clicked_at: (email.sent_at + 2.hours if clicked))
  end

  def pick(rule) = described_class.new(org, rule).followers.pluck(:email).sort
  def one(condition) = pick({ "conditions" => [ condition ] })

  describe "rules saved before groups" do
    def old_follower(email, *purchases)
      f = follow(email)
      purchases.each_with_index do |(production, at), i|
        listing = TicketListing.create!(show: show_for(production, 1.week.ago), status: "on_sale")
        order = TicketOrder.create!(organization: org, ticket_listing: listing, status: "paid", channel: "online", money_path: "cocoscout",
                                    fee_mode: "buyer", buyer_email: "x@example.com", buyer_name: "X")
        f.follower_sources.create!(kind: "checkout", production: production, ticket_order: order, occurred_at: at || (i + 1).weeks.ago)
      end
      f
    end

    it "still pick by what they bought, never bought, how often, and how lately, and only people on a list" do
      old_follower("regular@example.com", [ in_house, 1.week.ago ], [ in_house, 3.weeks.ago ], [ dans, 5.weeks.ago ])
      old_follower("dans@example.com", [ dans, 2.months.ago ])
      old_follower("lapsed@example.com", [ in_house, 8.months.ago ])
      nobody = Follower.for!(org, "notonalist@example.com", consented: false)
      nobody.follower_sources.create!(kind: "checkout", production: in_house, occurred_at: 1.day.ago)

      expect(pick("conditions" => [ { "type" => "bought", "target" => "list:#{dan_list.id}" } ])).to eq(%w[dans@example.com regular@example.com])
      expect(pick("conditions" => [ { "type" => "bought", "target" => "list:#{dan_list.id}" }, { "type" => "never_bought", "target" => "type:in_house" } ]))
        .to eq(%w[dans@example.com])
      expect(pick("conditions" => [ { "type" => "times_at_least", "count" => "3" } ])).to eq(%w[regular@example.com])
      expect(pick("conditions" => [ { "type" => "last_bought", "when" => "before", "date" => 6.months.ago.to_date.to_s } ])).to eq(%w[lapsed@example.com])
      expect(pick("match" => "any", "conditions" => [ { "type" => "times_at_least", "count" => 3 }, { "type" => "last_bought", "when" => "before", "date" => 6.months.ago.to_date.to_s } ]))
        .to eq(%w[lapsed@example.com regular@example.com])
      expect(pick("conditions" => [ { "type" => "bought", "target" => "any" } ])).not_to include("notonalist@example.com")
      expect(pick("conditions" => [ { "type" => "joined_from", "kind" => "checkout" } ])).to eq(%w[dans@example.com lapsed@example.com regular@example.com])
      expect(pick("conditions" => [ { "type" => "on_list", "list_id" => main.id } ]).size).to eq(3)
    end
  end

  describe "tickets" do
    let!(:past) { show_for(in_house, 2.weeks.ago) }
    let!(:coming) { show_for(in_house, 2.weeks.from_now) }
    let!(:dans_night) { show_for(dans, 3.weeks.ago) }
    let!(:ann) { follow("ann@example.com") }
    let!(:bob) { follow("bob@example.com") }
    let!(:cy) { follow("cy@example.com") }

    it "picks who bought tickets to any show, a production, one date, a kind of show, or a contractor's shows, within a stretch of time" do
      contractor = create(:contractor, organization: org, name: "Dan Feltey")
      create(:contract, organization: org, contractor: contractor, production: dans, status: :active)
      buy(ann, past, at: 2.weeks.ago)
      buy(bob, dans_night, at: 3.weeks.ago)
      buy(cy, past, at: 14.months.ago)

      expect(one("type" => "bought", "target" => "any")).to eq(%w[ann@example.com bob@example.com cy@example.com])
      expect(one("type" => "bought", "target" => "production:#{in_house.id}")).to eq(%w[ann@example.com cy@example.com])
      expect(one("type" => "bought", "target" => "show:#{dans_night.id}")).to eq(%w[bob@example.com])
      expect(one("type" => "bought", "target" => "genre:variety")).to eq(%w[ann@example.com cy@example.com])
      expect(one("type" => "bought", "target" => "contractor:#{contractor.id}")).to eq(%w[bob@example.com])
      expect(one("type" => "bought", "target" => "genre:variety", "when" => "within", "amount" => 12, "unit" => "months")).to eq(%w[ann@example.com])
      expect(one("type" => "bought", "target" => "any", "when" => "before", "date" => 1.year.ago.to_date.to_s)).to eq(%w[cy@example.com])
      expect(one("type" => "bought", "target" => "any", "when" => "after", "date" => 16.days.ago.to_date.to_s)).to eq(%w[ann@example.com])
    end

    it "picks who never bought, or did not buy in a stretch of time" do
      buy(ann, past, at: 2.weeks.ago)
      buy(cy, past, at: 14.months.ago)

      expect(one("type" => "never_bought", "target" => "any")).to eq(%w[bob@example.com])
      expect(one("type" => "never_bought", "target" => "production:#{dans.id}")).to eq(%w[ann@example.com bob@example.com cy@example.com])
      expect(one("type" => "never_bought", "target" => "any", "when" => "within", "amount" => 6, "unit" => "months")).to eq(%w[bob@example.com cy@example.com])
    end

    it "picks who has, and who does not have, a ticket to a date that is still coming" do
      buy(ann, coming, at: 1.day.ago)
      buy(bob, past, at: 2.weeks.ago)
      buy(cy, coming, at: 1.day.ago, status: "refunded")

      expect(one("type" => "has_ticket", "target" => "any")).to eq(%w[ann@example.com])
      expect(one("type" => "has_ticket", "target" => "show:#{coming.id}")).to eq(%w[ann@example.com])
      expect(one("type" => "has_ticket", "target" => "production:#{in_house.id}")).to eq(%w[ann@example.com])
      expect(one("type" => "has_ticket", "target" => "show:#{past.id}")).to eq([])
      expect(one("type" => "no_ticket", "target" => "show:#{coming.id}")).to eq(%w[bob@example.com cy@example.com])
    end

    it "counts a ticket held under the follower's address even when the purchase was never recorded" do
      buy(ann, coming, at: 1.day.ago, record: false)

      expect(one("type" => "has_ticket", "target" => "show:#{coming.id}")).to eq(%w[ann@example.com])
      expect(one("type" => "no_ticket", "target" => "show:#{coming.id}")).to eq(%w[bob@example.com cy@example.com])
    end

    it "picks who came at least so many times in a stretch of time, counting dates" do
      other_past = show_for(in_house, 5.weeks.ago)
      buy(ann, past, at: 2.weeks.ago)
      buy(ann, other_past, at: 5.weeks.ago)
      buy(ann, dans_night, at: 3.weeks.ago)
      buy(bob, past, at: 2.weeks.ago)
      buy(bob, past, at: 15.days.ago)

      expect(one("type" => "times_at_least", "count" => 3, "when" => "within", "amount" => 12, "unit" => "months")).to eq(%w[ann@example.com])
      expect(one("type" => "times_at_least", "count" => 2)).to eq(%w[ann@example.com])
      expect(one("type" => "times_at_least", "count" => 2, "target" => "production:#{in_house.id}")).to eq(%w[ann@example.com])
      expect(one("type" => "times_at_least", "count" => 3, "when" => "within", "amount" => 4, "unit" => "weeks")).to eq([])
    end

    it "picks by when they first and last bought" do
      buy(ann, past, at: 10.days.ago)
      buy(bob, past, at: 8.months.ago)
      buy(bob, dans_night, at: 5.days.ago)
      buy(cy, past, at: 8.months.ago)

      expect(one("type" => "first_bought", "when" => "within", "amount" => 30, "unit" => "days")).to eq(%w[ann@example.com])
      expect(one("type" => "first_bought", "when" => "before", "date" => 1.month.ago.to_date.to_s)).to eq(%w[bob@example.com cy@example.com])
      expect(one("type" => "last_bought", "when" => "not_within", "amount" => 90, "unit" => "days")).to eq(%w[cy@example.com])
      expect(one("type" => "last_bought", "when" => "within", "amount" => 7, "unit" => "days")).to eq(%w[bob@example.com])
      expect(one("type" => "last_bought", "when" => "after", "date" => 2.weeks.ago.to_date.to_s)).to eq(%w[ann@example.com bob@example.com])
    end

    it "picks who spent at least an amount, less what was refunded" do
      buy(ann, past, total: 6_000)
      buy(ann, dans_night, total: 5_000)
      buy(bob, past, total: 12_000).update!(refunded_cents: 10_000)

      expect(one("type" => "spent_at_least", "dollars" => 100)).to eq(%w[ann@example.com])
      expect(one("type" => "spent_at_least", "dollars" => 20)).to eq(%w[ann@example.com bob@example.com])
    end

    it "picks who bought a kind of ticket, by its name" do
      buy(ann, past, tier: "VIP")
      buy(bob, past, tier: "General")
      buy(cy, past, tier: "VIP", status: "refunded")

      expect(one("type" => "bought_tier", "tier" => "vip")).to eq(%w[ann@example.com])
    end

    it "picks who bought for a party of so many or more" do
      buy(ann, past, tickets: 4)
      buy(bob, past, tickets: 2)
      buy(bob, dans_night, tickets: 2)

      expect(one("type" => "party_at_least", "count" => 4)).to eq(%w[ann@example.com])
      expect(one("type" => "party_at_least", "count" => 2)).to eq(%w[ann@example.com bob@example.com])
    end

    it "picks who used a discount code, any or one of them" do
      spring = org.ticket_discount_codes.create!(code: "SPRING", kind: "percent", percent: 10)
      fall = org.ticket_discount_codes.create!(code: "FALL", kind: "percent", percent: 10)
      buy(ann, past, code: spring)
      buy(bob, past, code: fall)
      buy(cy, past)

      expect(one("type" => "used_code", "code" => "any")).to eq(%w[ann@example.com bob@example.com])
      expect(one("type" => "used_code", "code" => spring.id)).to eq(%w[ann@example.com])
    end

    it "picks who was checked in at the door, and who held a ticket to a past date and wasn't" do
      buy(ann, past, checked_in: true)
      buy(bob, past)
      buy(cy, coming, at: 1.day.ago)

      expect(one("type" => "checked_in", "target" => "any")).to eq(%w[ann@example.com])
      expect(one("type" => "checked_in", "target" => "production:#{dans.id}")).to eq([])
      expect(one("type" => "not_checked_in", "target" => "any")).to eq(%w[bob@example.com])
      expect(one("type" => "not_checked_in", "target" => "show:#{past.id}")).to eq(%w[bob@example.com])
    end

    it "never reads another organization's orders, dates, or followers" do
      theirs = follow("ann@example.com", organization: other)
      their_show = show_for(other_production, 2.weeks.from_now)
      their_code = other.ticket_discount_codes.create!(code: "THEIRS", kind: "percent", percent: 10)
      buy(theirs, their_show, at: 1.day.ago, tickets: 6, tier: "VIP", total: 90_000, code: their_code, checked_in: true)

      expect(one("type" => "bought", "target" => "any")).to eq([])
      expect(one("type" => "bought", "target" => "production:#{other_production.id}")).to eq([])
      expect(one("type" => "bought", "target" => "show:#{their_show.id}")).to eq([])
      expect(one("type" => "bought", "target" => "genre:variety")).to eq([])
      expect(one("type" => "has_ticket", "target" => "any")).to eq([])
      expect(one("type" => "has_ticket", "target" => "show:#{their_show.id}")).to eq([])
      expect(one("type" => "times_at_least", "count" => 1)).to eq([])
      expect(one("type" => "first_bought", "when" => "within", "amount" => 30, "unit" => "days")).to eq([])
      expect(one("type" => "spent_at_least", "dollars" => 1)).to eq([])
      expect(one("type" => "bought_tier", "tier" => "VIP")).to eq([])
      expect(one("type" => "party_at_least", "count" => 2)).to eq([])
      expect(one("type" => "used_code", "code" => "any")).to eq([])
      expect(one("type" => "used_code", "code" => their_code.id)).to eq([])
      expect(one("type" => "checked_in", "target" => "any")).to eq([])
      expect(one("type" => "never_bought", "target" => "any")).to eq(%w[ann@example.com bob@example.com cy@example.com])
      expect(described_class.new(org, { "conditions" => [] }).followers.pluck(:organization_id).uniq).to eq([ org.id ])
    end
  end

  describe "courses" do
    it "picks who registered for a course, any or one of them, and not another organization's students" do
      course = create(:production, organization: org, name: "Improv 101", production_type: "course")
      their_course = create(:production, organization: other, name: "Their class", production_type: "course")
      ann = follow("ann@example.com")
      follow("bob@example.com")
      ann.follower_sources.create!(kind: "course", production: course, occurred_at: 1.week.ago)
      follow("ann@example.com", organization: other).follower_sources.create!(kind: "course", production: their_course, occurred_at: 1.week.ago)

      expect(one("type" => "registered_course", "target" => "any")).to eq(%w[ann@example.com])
      expect(one("type" => "registered_course", "target" => "production:#{course.id}")).to eq(%w[ann@example.com])
      expect(one("type" => "registered_course", "target" => "production:#{their_course.id}")).to eq([])
      expect(one("type" => "registered_course", "target" => "any", "when" => "before", "date" => 1.month.ago.to_date.to_s)).to eq([])
    end
  end

  describe "following" do
    let!(:old) { follow("old@example.com", created_at: 8.months.ago) }
    let!(:recent) { follow("recent@example.com", created_at: 3.days.ago) }

    it "picks by when they started following, including since the last email" do
      expect(one("type" => "followed", "when" => "within", "amount" => 30, "unit" => "days")).to eq(%w[recent@example.com])
      expect(one("type" => "followed", "when" => "before", "date" => 1.month.ago.to_date.to_s)).to eq(%w[old@example.com])
      expect(one("type" => "followed", "when" => "after", "date" => 1.month.ago.to_date.to_s)).to eq(%w[recent@example.com])
      expect(one("type" => "followed", "when" => "since_last_email")).to eq(%w[old@example.com recent@example.com])

      email_to(other, sent_at: 1.hour.ago)
      email_to(org, sent_at: 1.week.ago)
      expect(one("type" => "followed", "when" => "since_last_email")).to eq(%w[recent@example.com])
    end

    it "picks by how they joined and which list they are on, and not by another organization's list" do
      group = org.mailing_lists.create!(name: "Late shows")
      their_list = other.mailing_lists.create!(name: "Theirs")
      group.mailing_list_memberships.create!(follower: old)
      old.follower_sources.create!(kind: "upload", occurred_at: 8.months.ago)
      recent.follower_sources.create!(kind: "signup", occurred_at: 3.days.ago)
      their_list.mailing_list_memberships.create!(follower: follow("old@example.com", organization: other))

      expect(one("type" => "joined_from", "kind" => "upload")).to eq(%w[old@example.com])
      expect(one("type" => "joined_from", "kind" => "signup")).to eq(%w[recent@example.com])
      expect(one("type" => "on_list", "list_id" => group.id)).to eq(%w[old@example.com])
      expect(one("type" => "not_on_list", "list_id" => group.id)).to eq(%w[recent@example.com])
      expect(one("type" => "on_list", "list_id" => their_list.id)).to eq([])
    end
  end

  describe "emails" do
    let!(:ann) { follow("ann@example.com") }
    let!(:bob) { follow("bob@example.com") }
    let!(:cy) { follow("cy@example.com") }
    let!(:news) { email_to(org, subject: "Burlesque this month", sent_at: 10.days.ago) }
    let!(:older) { email_to(org, subject: "Last season", sent_at: 4.months.ago) }

    it "picks who was sent an email, one or any, and who was not" do
      copy(news, ann)
      copy(older, bob)
      copy(news, cy, status: "skipped")

      expect(one("type" => "sent_email", "email" => "any")).to eq(%w[ann@example.com bob@example.com])
      expect(one("type" => "sent_email", "email" => news.id)).to eq(%w[ann@example.com])
      expect(one("type" => "sent_email", "email" => "any", "when" => "within", "amount" => 30, "unit" => "days")).to eq(%w[ann@example.com])
      expect(one("type" => "not_sent_email", "email" => news.id)).to eq(%w[bob@example.com cy@example.com])
      expect(one("type" => "not_sent_email", "email" => "any")).to eq(%w[cy@example.com])
    end

    it "picks who opened, and who was sent it and didn't" do
      copy(news, ann, opened: true)
      copy(news, bob)
      copy(older, bob, opened: true)

      expect(one("type" => "opened", "email" => news.id)).to eq(%w[ann@example.com])
      expect(one("type" => "opened", "email" => "any")).to eq(%w[ann@example.com bob@example.com])
      expect(one("type" => "opened", "email" => "any", "when" => "within", "amount" => 60, "unit" => "days")).to eq(%w[ann@example.com])
      expect(one("type" => "not_opened", "email" => news.id)).to eq(%w[bob@example.com])
      expect(one("type" => "not_opened", "email" => "any", "when" => "within", "amount" => 60, "unit" => "days")).to eq(%w[bob@example.com])
      expect(one("type" => "not_opened", "email" => "any")).to eq([])
    end

    it "picks who clicked any link, or a date's button" do
      show = show_for(in_house, 2.weeks.from_now)
      profile = TicketingProfile.find_by(organization: org) || TicketingProfile.create!(organization: org, slug: "stars", enabled: true)
      listing = TicketListing.create!(show: show, status: "on_sale")
      path = Rails.application.routes.url_helpers.tickets_event_path(org: profile.slug, event: listing.slug)
      button = news.follower_email_links.create!(url: "https://cocoscout.test#{path}?utm_campaign=fe-#{news.id}", position: 0)
      elsewhere = news.follower_email_links.create!(url: "https://example.com/about", position: 1)
      FollowerEmailClick.create!(follower_email_delivery: copy(news, ann, clicked: true), follower_email_link: button, created_at: Time.current)
      FollowerEmailClick.create!(follower_email_delivery: copy(news, bob, clicked: true), follower_email_link: elsewhere, created_at: Time.current)
      copy(news, cy, opened: true)
      allow(FollowerEmailTickets).to receive(:for).and_return(FollowerEmailTickets::Sold.new(listing: listing, profile: profile))

      expect(one("type" => "clicked", "email" => "any", "link" => "any")).to eq(%w[ann@example.com bob@example.com])
      expect(one("type" => "clicked", "email" => news.id, "link" => "any")).to eq(%w[ann@example.com bob@example.com])
      expect(one("type" => "clicked", "email" => older.id, "link" => "any")).to eq([])
      expect(one("type" => "clicked", "email" => "any", "link" => "show:#{show.id}")).to eq(%w[ann@example.com])
    end

    it "picks who bought tickets from an email" do
      show = show_for(in_house, 2.weeks.from_now)
      listing = TicketListing.create!(show: show, status: "on_sale")
      TicketOrder.create!(organization: org, ticket_listing: listing, status: "paid", channel: "online", money_path: "cocoscout", fee_mode: "buyer",
                          buyer_email: "Ann@Example.com", buyer_name: "Ann", utm: { "campaign" => "fe-#{news.id}" })
      TicketOrder.create!(organization: org, ticket_listing: listing, status: "paid", channel: "online", money_path: "cocoscout", fee_mode: "buyer",
                          buyer_email: "bob@example.com", buyer_name: "Bob")

      expect(one("type" => "bought_from_email", "email" => news.id)).to eq(%w[ann@example.com])
      expect(one("type" => "bought_from_email", "email" => "any")).to eq(%w[ann@example.com])
      expect(one("type" => "bought_from_email", "email" => older.id)).to eq([])
    end

    it "picks who opened none of their last so many emails" do
      third = email_to(org, subject: "Third", sent_at: 1.day.ago)
      [ older, news, third ].each { |email| copy(email, ann) }
      copy(older, bob)
      copy(news, bob)
      copy(third, bob, opened: true)
      copy(third, cy)

      expect(one("type" => "opened_none_of_last", "count" => 3)).to eq(%w[ann@example.com])
      expect(one("type" => "opened_none_of_last", "count" => 1)).to eq(%w[ann@example.com cy@example.com])
    end

    it "never reads another organization's emails" do
      theirs = email_to(other, subject: "Theirs", sent_at: 1.day.ago)
      copy(theirs, follow("ann@example.com", organization: other), opened: true, clicked: true)

      expect(one("type" => "sent_email", "email" => "any")).to eq([])
      expect(one("type" => "sent_email", "email" => theirs.id)).to eq([])
      expect(one("type" => "opened", "email" => theirs.id)).to eq([])
      expect(one("type" => "clicked", "email" => theirs.id, "link" => "any")).to eq([])
      expect(one("type" => "bought_from_email", "email" => theirs.id)).to eq([])
      expect(one("type" => "opened_none_of_last", "count" => 1)).to eq([])
    end
  end

  describe "people" do
    it "picks who is in the cast, the crew or staff, or any of them, by the person or the person's address" do
      performer = create(:person, email: "performer@example.com")
      pool = create(:talent_pool, production: in_house)
      create(:talent_pool_membership, talent_pool: pool, member: performer)
      bartender = create(:person, email: "bartender@example.com")
      create(:organization_staff_member, organization: org, person: bartender)
      their_staff = create(:person, email: "theirs@example.com")
      create(:organization_staff_member, organization: other, person: their_staff)
      follow("performer@example.com").update_column(:person_id, performer.id)
      follow("bartender@example.com").update_column(:person_id, nil)
      follow("theirs@example.com")
      follow("audience@example.com")

      expect(one("type" => "in_team", "who" => "cast")).to eq(%w[performer@example.com])
      expect(one("type" => "in_team", "who" => "staff")).to eq(%w[bartender@example.com])
      expect(one("type" => "in_team", "who" => "any")).to eq(%w[bartender@example.com performer@example.com])
      expect(one("type" => "not_in_team", "who" => "any")).to eq(%w[audience@example.com theirs@example.com])
    end

    it "picks who is in another segment, and nobody for a segment that is another organization's or contains itself" do
      show = show_for(in_house, 2.weeks.ago)
      ann = follow("ann@example.com")
      follow("bob@example.com")
      buy(ann, show)
      buyers = org.segments.create!(name: "Buyers", rule: { "conditions" => [ { "type" => "bought", "target" => "any" } ] })
      theirs = other.segments.create!(name: "Theirs", rule: { "conditions" => [] })

      expect(one("type" => "in_segment", "segment_id" => buyers.id)).to eq(%w[ann@example.com])
      expect(one("type" => "not_in_segment", "segment_id" => buyers.id)).to eq(%w[bob@example.com])
      expect(one("type" => "in_segment", "segment_id" => theirs.id)).to eq([])

      buyers.update_column(:rule, { "conditions" => [ { "type" => "in_segment", "segment_id" => buyers.id } ] })
      expect(buyers.followers.count).to eq(0)
    end
  end

  describe "groups" do
    it "ands and ors groups inside groups, in one query" do
      past = show_for(in_house, 2.weeks.ago)
      coming = show_for(in_house, 2.weeks.from_now)
      ann = follow("ann@example.com", created_at: 1.year.ago)
      bob = follow("bob@example.com", created_at: 2.days.ago)
      cy = follow("cy@example.com", created_at: 1.year.ago)
      dee = follow("dee@example.com", created_at: 1.year.ago)
      [ ann, bob, cy, dee ].each { |follower| buy(follower, past) }
      buy(dee, coming, at: 1.day.ago)
      news = email_to(org, sent_at: 5.days.ago)
      copy(news, ann, opened: true)
      copy(news, cy)

      rule = { "match" => "all", "conditions" => [
        { "type" => "bought", "target" => "genre:variety", "when" => "within", "amount" => 12, "unit" => "months" },
        { "match" => "any", "conditions" => [
          { "type" => "opened", "email" => "any", "when" => "within", "amount" => 60, "unit" => "days" },
          { "type" => "followed", "when" => "within", "amount" => 30, "unit" => "days" },
          { "match" => "all", "conditions" => [ { "type" => "has_ticket", "target" => "any" }, { "type" => "sent_email", "email" => "any" } ] } ] },
        { "type" => "no_ticket", "target" => "show:#{coming.id}" } ] }
      query = described_class.new(org, rule)

      expect(query.followers.pluck(:email).sort).to eq(%w[ann@example.com bob@example.com])
      expect(query.followers.to_sql.scan("SELECT \"followers\".*").size).to eq(1)
      expect(query.followers_at("1").pluck(:email).sort).to eq(%w[ann@example.com bob@example.com])
      expect(query.followers_at("1.0").pluck(:email)).to eq(%w[ann@example.com])
      expect(query.followers_at("2").pluck(:email).sort).to eq(%w[ann@example.com bob@example.com cy@example.com])
      expect(query.followers_after(1).count).to eq(4)
      expect(query.followers_after(2).count).to eq(2)
    end

    it "drops a group nested deeper than allowed, and anything it doesn't know" do
      deep = { "conditions" => [ { "conditions" => [ { "conditions" => [ { "conditions" => [ { "type" => "bought", "target" => "any" } ] } ] } ] },
                                 { "type" => "made_up" }, "nonsense" ] }
      expect(SegmentRules.clean(deep)).to eq("match" => "all", "conditions" => [])
    end
  end
end
