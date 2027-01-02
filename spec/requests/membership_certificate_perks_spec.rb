# frozen_string_literal: true

require "rails_helper"

# 1.7, §4: two more perks CocoScout does for a level's members. A gift
# certificate when they join and on each renewal, and tickets to bring a
# friend: checked in the level's window, issued when the membership is paid
# for, and waiting on Your account.
RSpec.describe "Membership perks: a gift certificate and tickets to bring a friend", type: :request do
  let(:password) { "Password123!" }
  let(:owner) { create(:user, password: password) }
  let(:org) { create(:organization, :pro, name: "Stars & Garters", owner: owner) }
  let!(:role) { create(:organization_role, :manager, user: owner, organization: org) }
  let!(:profile) { TicketingProfile.for(org).tap { |p| p.update!(enabled: true, slug: "starsandgarters") } }
  let(:level) { org.ticket_membership_levels.create!(name: "Garter Club", price_cents: 12_000, status: "on_sale", certificate_cents: 2_500, guest_tickets: 2) }

  def member!(attrs = {})
    org.ticket_memberships.create!({ level: level, holder_name: "Maya Ellis", holder_email: "maya.ellis@example.com", status: "pending",
                                     starts_on: Date.current, ends_on: 1.year.from_now.to_date, price_cents: 12_000, total_cents: 12_000, org_net_cents: 12_000, perks: level.perks_now }.merge(attrs))
  end

  it "saves both from the level's window, and names them among the level's perks" do
    post handle_signin_path, params: { email_address: owner.email_address, password: password }
    get manage_path
    post manage_ticket_membership_levels_path, params: { ticket_membership_level: {
      name: "Inner Circle", price: "240", period_months: "12", status: "on_sale", certificate_on: "1", certificate: "50.00", guest_on: "1", guest_tickets: "1"
    } }
    made = org.ticket_membership_levels.find_by!(name: "Inner Circle")
    expect(made).to have_attributes(certificate_cents: 5_000, guest_tickets: 1)
    expect(made.perk_words).to include("A $50 gift certificate when you join and each time you renew", "1 ticket to bring a friend")

    patch manage_ticket_membership_level_path(made), params: { ticket_membership_level: { name: "Inner Circle", price: "240", period_months: "12", status: "on_sale",
                                                                                           certificate_on: "0", guest_on: "0" } }
    expect(made.reload).to have_attributes(certificate_cents: 0, guest_tickets: 0)

    get manage_ticket_membership_levels_path
    expect(response.body).to include("A gift certificate", "When they join, and on each renewal. It never expires.", "Tickets to bring a friend")
  end

  it "issues both when the membership is paid for, once, and never expiring" do
    membership = member!
    Ticketing::Memberships.settle!(membership, paid_at: Time.current)
    Ticketing::Memberships.certificate_perks!(membership.reload)
    certificates = org.ticket_gift_certificates.where(origin: "membership").to_a
    expect(certificates.size).to eq(2)
    expect(certificates.map(&:recipient_email).uniq).to eq([ "maya.ellis@example.com" ])
    expect(certificates.map(&:expires_on)).to eq([ nil, nil ])
    expect(certificates.find { |c| !c.in_tickets? }.remaining_cents).to eq(2_500)
    expect(certificates.find(&:in_tickets?).remaining_tickets).to eq(2)
  end

  it "issues them again on a renewal, but not with every month of a membership paid monthly" do
    first = member!(pay_mode: "monthly", ends_on: 1.month.from_now.to_date)
    Ticketing::Memberships.settle!(first, paid_at: Time.current)
    second = member!(pay_mode: "monthly", renewed_from: first, starts_on: 1.month.from_now.to_date, ends_on: 2.months.from_now.to_date)
    Ticketing::Memberships.settle!(second, paid_at: Time.current)
    expect(org.ticket_gift_certificates.where(origin: "membership").count).to eq(2)

    org.ticket_gift_certificates.update_all(created_at: 13.months.ago)
    third = member!(renewed_from: second)
    Ticketing::Memberships.settle!(third, paid_at: Time.current)
    expect(org.ticket_gift_certificates.where(origin: "membership").count).to eq(4)
  end

  it "shows them on Your account once the email is proved" do
    Ticketing::Memberships.settle!(member!, paid_at: Time.current)
    code = "482913"
    org.ticket_buyer_verifications.create!(email: "maya.ellis@example.com", code_digest: TicketBuyerVerification.digest(code), expires_at: 10.minutes.from_now)
    post tickets_account_verify_path(org: "starsandgarters"), params: { email: "maya.ellis@example.com", code: code }
    get tickets_account_path(org: "starsandgarters")
    expect(response.body).to include("Gift certificates", "$25.00 left", "2 tickets left", "It never expires", "with no code to type")
  end
end
