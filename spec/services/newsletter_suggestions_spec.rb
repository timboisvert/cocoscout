# frozen_string_literal: true

require "rails_helper"

# "Worth an email" (newsletters plan, step 8): new dates on sale, and dates
# that are close and selling slowly.
RSpec.describe NewsletterSuggestions do
  let(:owner) { create(:user) }
  let!(:org) { create(:organization, :pro, name: "Stars & Garters", owner: owner) }
  let(:main) { MailingList.main_for!(org) }
  let!(:profile) { TicketingProfile.for(org).tap { |p| p.update!(enabled: true, slug: "starsandgarters") } }
  let(:production) { create(:production, organization: org, name: "Laugh-Along, Live!") }

  def date(days, production: self.production, on_sale_at: nil, created: 30.days.ago, seats: 80, status: "on_sale")
    show = create(:show, production: production, date_and_time: days.days.from_now.change(hour: 20))
    listing = TicketListing.create!(show: show, status: status, on_sale_at: on_sale_at)
    listing.update_columns(created_at: created)
    listing.ticket_tiers.create!(name: "General", price_cents: 2_000, quantity: seats) if seats
    show
  end

  def sell(show, count)
    listing = show.ticket_listing
    order = create(:ticket_order, organization: org, ticket_listing: listing, status: "paid", paid_at: Time.current)
    count.times { order.tickets.create!(ticket_tier: listing.ticket_tiers.first, ticket_listing: listing, status: "valid", price_cents: 2_000) }
  end

  def followers(count)
    count.times { |n| main.mailing_list_memberships.create!(follower: Follower.for!(org, "f#{n}@example.com")) }
  end

  def rows = described_class.for(org.reload)

  before { followers(3) }

  it "suggests nothing when nothing is new or slow, or when nobody is on the main list" do
    date(30)
    expect(rows).to be_empty
    slow = date(6)
    expect(rows.map(&:key)).to eq([ "slow-#{slow.id}" ])
    main.mailing_list_memberships.destroy_all
    expect(rows).to be_empty
  end

  it "suggests a close date that is under 40% sold, with what the email would use" do
    show = date(6)
    sell(show, 31)
    row = rows.sole
    expect(row).to have_attributes(key: "slow-#{show.id}", start: "last_chance", show_id: show.id)
    expect(row.headline).to eq("Laugh-Along, Live! on #{show.date_and_time.strftime('%A, %B %-d')} has plenty of seats left")
    expect(row.line).to eq("It is 6 days away, and 31 of its 80 seats are taken.")
    expect(row.cost_line).to eq("It would go to 3 people and use 3 of your included emails.")

    sell(show, 1) # 32 of 80 is 40%
    expect(rows).to be_empty
  end

  it "leaves out a date too close or too far, one with no known number of seats, and one not on sale" do
    date(1)
    date(20)
    date(6, seats: nil)
    date(7, status: "paused")
    expect(rows).to be_empty
  end

  it "gives one slow row per production, for its soonest date, and none for one an email named this week" do
    first = date(5)
    date(9)
    other = date(8, production: create(:production, organization: org, name: "Open Mic"))
    expect(rows.map(&:key)).to eq([ "slow-#{first.id}", "slow-#{other.id}" ])

    org.follower_emails.create!(subject: "This week", status: "sent", sent_at: 2.days.ago,
                                blocks: [ { "id" => "s", "type" => "show", "show_id" => first.id } ])
    expect(rows.map(&:key)).to include("slow-#{other.id}")
    expect(rows.map(&:key)).not_to include("slow-#{first.id}")
  end

  it "suggests a production whose tickets just went on sale, naming the dates in words" do
    one = date(40, created: 2.days.ago)
    two = date(41, on_sale_at: 1.day.ago)
    date(42, on_sale_at: 3.days.from_now) # not on sale yet
    date(43, created: 20.days.ago) # on sale for a while
    row = rows.sole
    expect(row).to have_attributes(key: "new-#{one.id}", start: "just_added", show_id: one.id)
    expect(row.headline).to eq("Tickets for Laugh-Along, Live! just went on sale")
    expect(row.line).to eq("#{one.date_and_time.strftime('%A, %B %-d')} and #{two.date_and_time.strftime('%A, %B %-d')} aren't in any of your emails yet.")
    expect(row.line).not_to match(/\b2 dates\b/)
  end

  it "drops a new date once a draft names it, but not for a draft's block of everything coming up" do
    one = date(40, created: 2.days.ago)
    org.follower_emails.create!(subject: "Soon", blocks: [ { "id" => "u", "type" => "shows", "mode" => "upcoming", "days" => 60, "show_ids" => [] } ])
    expect(rows.map(&:key)).to eq([ "new-#{one.id}" ])
    org.follower_emails.create!(subject: "New", blocks: [ { "id" => "p", "type" => "shows", "mode" => "pick", "show_ids" => [ one.id ] } ])
    expect(rows).to be_empty
  end

  it "drops a new date that went out this week in a block of everything coming up" do
    date(40, created: 2.days.ago)
    org.follower_emails.create!(subject: "This month", status: "sent", sent_at: 1.day.ago,
                                blocks: [ { "id" => "u", "type" => "shows", "mode" => "upcoming", "days" => 60, "show_ids" => [] } ])
    expect(rows).to be_empty
  end

  it "is gone once an email was started from it, or after Not now" do
    slow = date(6)
    fresh = date(40, created: 1.day.ago, production: create(:production, organization: org, name: "Open Mic"))
    expect(rows.map(&:key)).to eq([ "slow-#{slow.id}", "new-#{fresh.id}" ])

    org.follower_emails.create!(subject: "Last chance", suggestion_key: "slow-#{slow.id}")
    expect(rows.map(&:key)).to eq([ "new-#{fresh.id}" ])

    described_class.dismiss!(org, "new-#{fresh.id}")
    expect(org.reload.newsletter_suggestions_dismissed).to eq([ "new-#{fresh.id}" ])
    expect(rows).to be_empty
  end

  it "keeps the last 200 dismissed, and shows three rows at most" do
    205.times { |n| described_class.dismiss!(org, "old-#{n}") }
    expect(org.reload.newsletter_suggestions_dismissed.size).to eq(200)
    expect(org.newsletter_suggestions_dismissed.last).to eq("old-204")

    4.times { |n| date(5 + n, production: create(:production, organization: org, name: "Show #{n}")) }
    expect(rows.size).to eq(3)
  end

  it "says what the email would cost when it comes out of a pack, or needs one" do
    date(6)
    sent = org.follower_emails.create!(subject: "Big one", status: "sent", sent_at: 1.hour.ago, recipient_count: 500)
    500.times.each_slice(250) do |slice|
      FollowerEmailDelivery.insert_all(slice.map { |n| { follower_email_id: sent.id, email: "p#{n}@example.com", status: "sent", sent_at: 1.hour.ago, created_at: Time.current, updated_at: Time.current } })
    end
    expect(rows.sole.cost_line).to eq("It would go to 3 people. You have 0 emails left, so sending it would take 1 more pack of 1,000 emails, $5.00.")

    org.follower_email_blocks.create!(bought_by: owner, paid_by: "bill", emails: 1_000, price_cents: 500)
    expect(rows.sole.cost_line).to eq("It would go to 3 people and cost $0.02, from the emails you have paid for.")
  end

  it "counts a date sold by another organization under a contract only when it is sold on CocoScout" do
    venue = create(:organization, name: "The Venue")
    TicketingProfile.for(venue).update!(enabled: true, slug: "thevenue")
    theirs = create(:show, production: create(:production, organization: venue, name: "Laugh-Along at The Venue"), date_and_time: 6.days.from_now.change(hour: 20))
    listing = TicketListing.create!(show: theirs, status: "on_sale")
    listing.ticket_tiers.create!(name: "General", price_cents: 2_000, quantity: 50)
    mine = create(:show, production: production, date_and_time: theirs.date_and_time, linked_show: theirs)
    expect(rows.map(&:key)).to eq([ "slow-#{mine.id}" ])
    listing.update!(status: "paused")
    expect(rows).to be_empty
  end
end
