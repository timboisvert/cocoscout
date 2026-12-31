# frozen_string_literal: true

require "rails_helper"

# A checkout with no ticket order in it (a membership, a credit pass) when the
# organization absorbs the fees. Pricing kept one buyer-paid fee per ticket
# order only, so with none to add the membership's or the pass's was missing
# and the checkout raised (found 2026-12-30).
RSpec.describe "A membership or a pass with the fees absorbed", type: :request do
  let(:org) { create(:organization, :pro, name: "Stars & Garters") }
  let!(:profile) { TicketingProfile.for(org).tap { |p| p.update!(enabled: true, slug: "starsandgarters", default_fee_mode: "org") } }

  it "prices a membership at its own price, with our fee and processing out of it" do
    level = org.ticket_membership_levels.create!(name: "Garter Club", price_cents: 12_000, period_months: 12, status: "on_sale", discount_percent: 10)

    post tickets_members_join_path(org: "starsandgarters"), params: { level_id: level.id }
    purchase = TicketPurchase.order(:id).last
    expect(response).to redirect_to(tickets_membership_purchase_path(token: purchase.token))

    membership = purchase.ticket_memberships.first
    expect(membership.total_cents).to eq(12_000)
    expect(membership.buyer_fee_cents).to eq(0)
    expect(membership.platform_fee_cents).to be_positive
    expect(membership.org_net_cents).to eq(12_000 - membership.processing_cents - membership.platform_fee_cents)
    expect(purchase.total_cents).to eq(12_000)
    expect(purchase.buyer_fee_cents).to eq(0)

    get tickets_membership_purchase_path(token: purchase.token)
    expect(response).to have_http_status(:ok)
    expect(response.body).to include("Pay $120.00")
  end

  it "prices a credit pass at its own price" do
    production = create(:production, organization: org, name: "Twilight")
    pass = org.ticket_passes.create!(name: "Twilight Punch Card", kind: "punch_card", price_cents: 6_000, credits: 5, ends_on: 40.days.from_now.to_date,
                                     status: "on_sale", coverages_attributes: [ { production_id: production.id } ])

    purchase = TicketPassCredits.start!(pass: pass, quantity: 1)
    holding = purchase.ticket_pass_holdings.first
    expect(holding.total_cents).to eq(6_000)
    expect(holding.buyer_fee_cents).to eq(0)
    expect(holding.org_net_cents).to eq(6_000 - holding.processing_cents - holding.platform_fee_cents)
    expect(purchase.total_cents).to eq(6_000)
  end

  it "still adds the fees for a membership when buyers pay them" do
    profile.update!(default_fee_mode: "buyer")
    level = org.ticket_membership_levels.create!(name: "Garter Club", price_cents: 12_000, period_months: 12, status: "on_sale", discount_percent: 10)

    post tickets_members_join_path(org: "starsandgarters"), params: { level_id: level.id }
    membership = TicketPurchase.order(:id).last.ticket_memberships.first
    expect(membership.buyer_fee_cents).to be_positive
    expect(membership.total_cents).to eq(12_000 + membership.buyer_fee_cents)
  end
end
