# frozen_string_literal: true

# A paid order of two tickets at a box office, for the wallet specs.
RSpec.shared_context "with tickets for a wallet" do
  let(:org) { create(:organization, :pro, name: "Stars & Garters") }
  let!(:profile) { TicketingProfile.for(org).tap { |p| p.update!(enabled: true, slug: "starsandgarters") } }
  let(:production) { create(:production, organization: org, name: "Improvised Animorphs") }
  let(:show) { create(:show, production: production, date_and_time: 5.days.from_now.change(hour: 19, min: 30)) }
  let!(:listing) { TicketListing.create!(show: show, status: "on_sale") }
  let!(:general) { listing.ticket_tiers.create!(name: "General", price_cents: 2_000, quantity: 60) }
  let(:order) do
    create(:ticket_order, ticket_listing: listing, status: "paid", paid_at: Time.current, expires_at: nil, buyer_name: "Avery Buyer").tap do |paid|
      2.times { create(:ticket, ticket_order: paid, ticket_tier: general) }
    end
  end
  let(:tickets) { order.tickets.order(:id).to_a }
  let(:ticket) { tickets.first }
end
