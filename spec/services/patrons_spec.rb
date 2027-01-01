# frozen_string_literal: true

require "rails_helper"

# Patrons (the 1.7 plan's §3): one record per person who purchased or gave
# at an organization, matched by email within it.
RSpec.describe Patrons do
  let(:org) { create(:organization, :pro, name: "Stars & Garters") }
  let!(:profile) { TicketingProfile.for(org).tap { |p| p.update!(enabled: true, slug: "starsandgarters") } }
  let(:production) { create(:production, organization: org, name: "Burlesque Bingo") }
  let(:show) { create(:show, production: production, date_and_time: 3.days.ago.change(hour: 19)) }
  let(:listing) { TicketListing.create!(show: show, status: "on_sale") }
  let(:tier) { listing.ticket_tiers.create!(name: "General", price_cents: 2_000) }

  def paid_order(email:, name: "Maya Ellis", total: 2_000, tickets: 2, one: listing)
    order = TicketOrder.create!(organization: org, ticket_listing: one, status: "paid", buyer_name: name, buyer_email: email,
                                fee_mode: "buyer", subtotal_cents: total, total_cents: total, paid_at: Time.current)
    tickets.times { order.tickets.create!(ticket_listing: one, ticket_tier: tier, status: "valid", price_cents: total / tickets) }
    order
  end

  it "makes one patron per email, whatever its case, and fills in what's missing later" do
    first = described_class.attach!(org, email: "Maya.Ellis@example.com")
    again = described_class.attach!(org, email: " maya.ellis@EXAMPLE.com ", name: "Maya Ellis", phone: "(312) 555-0142")

    expect(again).to eq(first)
    expect(first.reload).to have_attributes(name: "Maya Ellis", phone: "(312) 555-0142")
    expect(first.email_list).to eq([ "maya.ellis@example.com" ])
    expect(Patron.count).to eq(1)
  end

  it "keeps each organization's patrons apart" do
    other = create(:organization, :pro)
    TicketingProfile.for(other).update!(enabled: true)
    mine = described_class.attach!(org, email: "maya.ellis@example.com")
    theirs = described_class.attach!(other, email: "maya.ellis@example.com")

    expect(theirs).not_to eq(mine)
    expect(theirs.organization).to eq(other)
  end

  it "makes none for an organization that isn't on Pro, or doesn't use Ticketing, or for something that isn't an email" do
    courses_only = create(:organization, :pro)
    not_pro = create(:organization)
    TicketingProfile.for(not_pro).update!(enabled: true)

    expect(described_class.attach!(courses_only, email: "maya.ellis@example.com")).to be_nil
    expect(described_class.attach!(not_pro, email: "maya.ellis@example.com")).to be_nil
    expect(described_class.attach!(org, email: "not an email")).to be_nil
    expect(Patron.count).to eq(0)
  end

  it "attaches a paid order when it's saved, and never a checkout that wasn't paid" do
    pending = TicketOrder.create!(organization: org, ticket_listing: listing, status: "pending", buyer_name: "Maya Ellis",
                                  buyer_email: "maya.ellis@example.com", fee_mode: "buyer")
    expect(pending.reload.patron).to be_nil

    pending.update!(status: "paid", paid_at: Time.current)
    expect(pending.reload.patron).to have_attributes(name: "Maya Ellis", origin: "purchase")
  end

  it "attaches a donation, and the patron's origin says so" do
    gift = TicketDonation.create!(organization: org, status: "paid", donor_name: "Dana Whitfield", donor_email: "dana.whitfield@example.com",
                                  amount_cents: 10_000, total_cents: 10_000, paid_at: Time.current)

    expect(gift.reload.patron).to have_attributes(name: "Dana Whitfield", origin: "donation")
  end

  it "backfills records that were saved without callbacks, and works out the figures" do
    order = paid_order(email: "maya.ellis@example.com")
    order.tickets.first.update!(status: "checked_in", checked_in_at: show.date_and_time)
    gift = TicketDonation.create!(organization: org, status: "paid", donor_name: "Maya Ellis", donor_email: "maya.ellis@example.com",
                                  amount_cents: 2_500, total_cents: 2_500, paid_at: Time.current)
    Patron.destroy_all
    expect(order.reload.patron_id).to be_nil

    expect(described_class.backfill!(org)).to eq(2)

    patron = Patron.sole
    expect([ order.reload.patron, gift.reload.patron ]).to all(eq(patron))
    expect(patron).to have_attributes(tickets_count: 2, dates_attended: 1, spent_cents: 2_000, given_cents: 2_500, gifts_count: 1, member: false)
    expect(patron.last_visit_at.to_i).to eq(show.date_and_time.to_i)
  end

  it "merges two patrons: both emails, the orders, and the notes land on the one that stays" do
    keep = paid_order(email: "maya.ellis@example.com").reload.patron
    other_order = paid_order(email: "maya@ellisdesign.example", name: "M. Ellis", total: 3_000)
    gone = other_order.reload.patron
    gone.notes.create!(body: "Likes Table 4, on the aisle.", written_by: "Rosa Jimenez")

    described_class.merge!(keep, gone)

    expect(Patron.where(id: gone.id)).to be_empty
    expect(keep.reload.email_list).to eq([ "maya.ellis@example.com", "maya@ellisdesign.example" ])
    expect(other_order.reload.patron).to eq(keep)
    expect(keep.notes.pluck(:body)).to eq([ "Likes Table 4, on the aisle." ])
    expect(keep.spent_cents).to eq(5_000)
    # A purchase under either email lands on the one patron from now on.
    expect(described_class.attach!(org, email: "maya@ellisdesign.example")).to eq(keep)
  end

  it "removes a patron's details and leaves the orders as they are" do
    order = paid_order(email: "maya.ellis@example.com")
    patron = order.reload.patron
    patron.notes.create!(body: "A note.")

    described_class.remove_details!(patron)

    expect(Patron.count).to eq(0)
    expect(PatronEmail.count).to eq(0)
    expect(PatronNote.count).to eq(0)
    expect(order.reload).to have_attributes(patron_id: nil, buyer_email: "maya.ellis@example.com", status: "paid")
    # A later purchase makes a new patron.
    expect(paid_order(email: "maya.ellis@example.com").reload.patron).to be_present
  end

  it "names a household by the people in it, and ends one that's down to one person" do
    maya = described_class.attach!(org, email: "maya.ellis@example.com", name: "Maya Ellis")
    jordan = described_class.attach!(org, email: "jordan.ellis@example.com", name: "Jordan Ellis")
    household = PatronHousehold.create!(organization: org)
    [ maya, jordan ].each { |patron| patron.update!(household: household) }

    expect(household.name).to eq("Maya and Jordan Ellis")
    expect(maya.household_members).to eq([ jordan ])

    jordan.update!(household: nil)
    household.tidy!
    expect(PatronHousehold.count).to eq(0)
    expect(maya.reload.household).to be_nil
  end
end
