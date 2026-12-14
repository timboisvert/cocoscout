# frozen_string_literal: true

require "rails_helper"

# Refund on a member's page (the 1.7 plan's "Fix on main first" item 5; Tim,
# 2026-12-13): what they saved with it is shown, not subtracted; the amount
# is the manager's, in a pink window; part keeps the membership, all of it
# ends it.
RSpec.describe "Refunding a membership", type: :request do
  let(:password) { "Password123!" }
  let(:owner) { create(:user, password: password) }
  let(:org) { create(:organization, :pro, name: "Stars & Garters", owner: owner) }
  let(:level) { org.ticket_membership_levels.create!(name: "Friend", price_cents: 6_000, status: "on_sale") }
  let(:membership) do
    purchase = Ticketing::Memberships.start!(level: level, email: "bella@example.com", name: "Bella Swan")
    purchase.update!(stripe_payment_intent_id: "pi_member")
    Ticketing::Memberships.settle!(purchase.ticket_memberships.first, paid_at: 3.days.ago)
    purchase.ticket_memberships.first.reload
  end

  before do
    TicketingProfile.for(org).update!(enabled: true)
    create(:organization_role, :manager, user: owner, organization: org)
    post handle_signin_path, params: { email_address: owner.email_address, password: password }
    get manage_path
    allow(Stripe::Refund).to receive(:create).and_return(double(id: "re_part"), double(id: "re_rest"))
  end

  def page = Nokogiri::HTML(response.body)
  def money(cents) = ActiveSupport::NumberHelper.number_to_currency(cents / 100.0)

  it "shows what the member saved, refunds part and keeps the membership, then the rest, which ends it" do
    order = create(:ticket_order, ticket_listing: create(:ticket_listing, organization: org), ticket_membership_id: membership.id, status: "paid")
    create(:ticket, ticket_order: order, discount_cents: 400)
    create(:ticket, ticket_order: order, discount_cents: 400)
    total = membership.total_cents

    get manage_ticket_membership_path(membership.token)
    expect(page.at_css("[data-membership-refund]").text.squish).to include("Refund", "All of it ends the membership today", "Bella Swan has saved $8.00 with it so far, on 1 order.")
    window = page.at_css("#membership-refund")
    expect(window.at_css(".from-pink-500").text.squish).to eq("Refund Bella Swan's membership")
    expect(window.at_css("input#membership_refund_amount")["value"]).to eq(format("%.2f", total / 100.0))
    expect(window.text.squish).to include("Up to #{money(total)} can be refunded.", "Bella Swan has saved $8.00 with it so far")
    expect(window.css("button[type=submit]").map { |b| b.text.squish }).to eq([ "Refund" ])

    post manage_refund_ticket_membership_path(membership.token), params: { amount: "20" }
    expect(response).to redirect_to(manage_ticket_membership_path(membership.token))
    expect(flash[:notice]).to eq("$20.00 was refunded to Bella Swan.")
    expect(membership.reload.status).to eq("active")

    get manage_ticket_membership_path(membership.token)
    expect(page.at_css("[data-membership-refunded]").text.squish).to include("$20.00 on #{Date.current.strftime('%b %-d, %Y')}")
    expect(page.at_css("#membership-refund").text.squish).to include("and $20.00 has been refunded", "Up to #{money(total - 2_000)} can be refunded.")

    post manage_refund_ticket_membership_path(membership.token), params: { amount: format("%.2f", (total - 2_000) / 100.0) }
    expect(flash[:notice]).to eq("#{money(total - 2_000)} was refunded to Bella Swan. The membership has ended.")
    expect(membership.reload.status).to eq("canceled")

    get manage_ticket_membership_path(membership.token)
    expect(page.at_css("[data-membership-refund]")).to be_nil
    expect(page.at_css("#membership-refund")).to be_nil
  end

  it "says what's wrong with an amount it can't refund" do
    post manage_refund_ticket_membership_path(membership.token), params: { amount: "500" }
    expect(response).to redirect_to(manage_ticket_membership_path(membership.token))
    expect(flash[:alert]).to eq("You can refund at most #{money(membership.total_cents)}.")
    expect(membership.refunds).to be_empty
  end
end
