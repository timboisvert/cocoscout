# frozen_string_literal: true

require "rails_helper"

# 1.7, Renewals and monthly payments, the pages (the plan's §7): the
# settings page with its four questions, and Memberships as Members,
# Levels, and Perks, with the one window that adds or changes a level.
RSpec.describe "Memberships: the settings page, Levels, and Perks", type: :request do
  let(:password) { "Password123!" }
  let(:owner) { create(:user, password: password) }
  let(:org) { create(:organization, :pro, name: "Stars & Garters", owner: owner) }
  let!(:role) { create(:organization_role, :manager, user: owner, organization: org) }
  let!(:profile) { TicketingProfile.for(org).tap { |p| p.update!(enabled: true, slug: "starsandgarters") } }

  before do
    post handle_signin_path, params: { email_address: owner.email_address, password: password }
    get manage_path
  end

  def save_settings(attrs) = patch(manage_ticketing_settings_renewals_path, params: { ticketing_profile: attrs })

  describe "Ticketing settings → Renewals and monthly payments" do
    it "sits in the Money list below Donations, with four questions that are off until enabled" do
      get manage_ticketing_settings_section_path(section: "renewals")
      expect(response).to have_http_status(:ok)
      page = Nokogiri::HTML(response.body)
      labels = page.css("[data-section-list] a").map { |a| a.text.strip }
      expect(labels[labels.index("Donations") + 1]).to eq("Renewals and monthly payments")
      expect(page.css("[data-renewals-question] label.block").map { |l| l.text.strip }).to eq([
        "Can members renew on their card?", "Can members pay monthly?", "Do memberships carry sales tax?", "Can a season or a multi-show pass be paid over time?"
      ])
      expect(page.css("[data-renewals-question] input[type=checkbox][checked].peer")).to be_empty
      expect(response.body).to include("A ticket to one date is always paid in full.", "Which tax", "Your ticket tax", "A tax of its own", "Your accountant can say.",
                                       "What buyers can choose", "Every month until the first date", "Seats and tickets", "The buyer gets their money back",
                                       "You keep what was paid", "our 50 cents and card processing are on each payment")
      expect(response.body).not_to match(/turn it on|Stripe/)
    end

    it "saves the four answers, and what opens under each" do
      TicketTaxSetting.save!(org, name: "Sales tax", percent: "10.25", mode: "added")
      save_settings(members_renew_on_card: "1", members_pay_monthly: "1", membership_taxed: "1", membership_tax: "tickets",
                    pay_over_time: "1", pay_over_time_choices: %w[2 monthly bogus], pay_over_time_unpaid: "keep")
      expect(response).to redirect_to(manage_ticketing_settings_section_path(section: "renewals"))
      expect(profile.reload).to have_attributes(members_renew_on_card: true, members_pay_monthly: true, membership_tax: "tickets", pay_over_time: true,
                                                pay_over_time_choices: %w[2 monthly], pay_over_time_unpaid: "keep")
      get manage_ticketing_settings_section_path(section: "renewals")
      expect(response.body).to include("Sales tax, 10.25%, added on top, as set on Fees and taxes. A $120 year is $132.30.")

      save_settings(members_renew_on_card: "0", members_pay_monthly: "0", membership_taxed: "1", membership_tax: "own", membership_tax_name: "Amusement tax",
                    membership_tax_percent: "9", pay_over_time: "0")
      expect(profile.reload).to have_attributes(members_renew_on_card: false, membership_tax: "own", membership_tax_name: "Amusement tax", pay_over_time: false,
                                                pay_over_time_choices: %w[2 monthly])
      expect(profile.membership_tax_percent).to eq(9)

      # Off again: the tax of its own is kept for when it's enabled again.
      save_settings(membership_taxed: "0")
      expect(profile.reload).to have_attributes(membership_tax: "none", membership_tax_name: "Amusement tax")
    end

    it "refuses a tax of its own with no percentage, and paying over time with nothing to choose" do
      save_settings(membership_taxed: "1", membership_tax: "own", membership_tax_name: "Amusement tax", membership_tax_percent: "")
      expect(flash[:alert]).to eq("Enter the percentage of the membership's own tax, like 10.25.")
      expect(profile.reload.membership_tax).to eq("none")
      save_settings(pay_over_time: "1")
      expect(flash[:alert]).to eq("Choose at least one way buyers can pay over time.")
      expect(profile.reload.pay_over_time).to be(false)
    end
  end

  describe "Levels" do
    let!(:drink) { org.ticket_membership_perks.create!(name: "A drink at every show", position: 1) }
    let!(:seat) { org.ticket_membership_perks.create!(name: "A seat held until 15 minutes before", position: 2) }
    let(:window) do
      { name: "Garter Club", status: "on_sale", price: "120.00", period_months: "12", discount_on: "1", discount_percent: "15", presale_on: "1", presale_days: "7",
        free_exchanges: "1", better_seats: "0", section_upgrade: "0", description: "A year of Stars & Garters at the member price." }
    end

    it "adds a level in the window with its perks, and lists it as a row to read" do
      post manage_ticket_membership_levels_path, params: { ticket_membership_level: window.merge(perk_ids: [ drink.id ], new_perks: [ "Two guest tickets each year", "a drink at every show" ]) }
      expect(response).to redirect_to(manage_ticket_membership_levels_path)
      expect(flash[:notice]).to eq("Garter Club added.")
      level = org.ticket_membership_levels.last
      expect(level).to have_attributes(price_cents: 12_000, discount_percent: 15, presale_days: 7, free_exchanges: true, renews_on_card: false, pays_monthly: false)
      expect(level.own_perks.map(&:name)).to eq([ "A drink at every show", "Two guest tickets each year" ])
      expect(org.ticket_membership_perks.count).to eq(3)

      get manage_ticket_membership_levels_path
      row = Nokogiri::HTML(response.body).at_css("[data-level-row='#{level.id}']")
      expect(row.at_css("[data-level-perks]").text).to eq("15% off tickets · Tickets 7 days before everyone else · Date exchanges at no charge · A drink at every show · Two guest tickets each year")
      expect(row.at_css("[data-level-pay]").text).to eq("Paid in full each year")
      expect(row.text).to include("On sale", "$120.00", "per year", "No members yet")
      expect(row.css("[data-row-actions]").size).to eq(1)
      # No fields and no switches on the page itself.
      expect(Nokogiri::HTML(response.body).css("[data-membership-levels] input:not([type=hidden])")).to be_empty
    end

    it "offers how its members can pay only when the settings page allows it, and saves it on the level" do
      level = org.ticket_membership_levels.create!(name: "Garter Club", price_cents: 12_000, status: "on_sale", position: 1)
      get manage_ticket_membership_levels_path
      expect(response.body).not_to include("How its members can pay")

      # A choice the window doesn't send stays as it was.
      patch manage_ticket_membership_level_path(level), params: { ticket_membership_level: window.merge(perk_ids: [ seat.id ]) }
      expect(level.reload).to have_attributes(renews_on_card: false, pays_monthly: false)
      expect(level.own_perks).to eq([ seat ])

      profile.update!(members_renew_on_card: true, members_pay_monthly: true)
      get manage_ticket_membership_levels_path
      pays = Nokogiri::HTML(response.body).at_css("[data-level-window='level_#{level.id}'] [data-level-pays]")
      expect(pays.text).to include("Renew on their card", "We remind them 40 and 14 days before.", "Pay monthly", "$10 each month on their card, until they stop.")

      patch manage_ticket_membership_level_path(level), params: { ticket_membership_level: window.merge(renews_on_card: "1", pays_monthly: "1") }
      expect(level.reload).to have_attributes(renews_on_card: true, pays_monthly: true)
      expect(level.own_perks).to be_empty
      get manage_ticket_membership_levels_path
      expect(Nokogiri::HTML(response.body).at_css("[data-level-row='#{level.id}'] [data-level-pay]").text).to eq("Can renew on their card, or pay $10 each month")

      # Only one of them allowed: the other leaves the window and the row.
      profile.update!(members_renew_on_card: false)
      get manage_ticket_membership_levels_path
      page = Nokogiri::HTML(response.body)
      expect(page.at_css("[data-level-window='level_#{level.id}'] [data-level-pays]").text).not_to include("Renew on their card")
      expect(page.at_css("[data-level-row='#{level.id}'] [data-level-pay]").text).to eq("Can pay $10 each month")
    end

    it "moves levels, and keeps what a member was promised when a level's perks change" do
      club = org.ticket_membership_levels.create!(name: "Garter Club", price_cents: 12_000, status: "on_sale", position: 1)
      inner = org.ticket_membership_levels.create!(name: "Inner Circle", price_cents: 30_000, status: "on_sale", position: 2)
      club.level_perks.create!(perk: drink)
      maya = org.ticket_memberships.create!(level: club, holder_name: "Maya Ellis", holder_email: "maya.ellis@example.com", status: "active", paid_at: Time.current,
                                            starts_on: Date.current, ends_on: Date.current + 1.year, price_cents: 12_000)
      expect(maya.perk_words).to eq([ "A drink at every show" ])

      patch manage_ticket_membership_levels_order_path, params: { levels: { "0" => { id: inner.id, position: 0 }, "1" => { id: club.id, position: 1 } } }
      expect(org.ticket_membership_levels.in_order.pluck(:name)).to eq([ "Inner Circle", "Garter Club" ])

      patch manage_ticket_membership_level_path(club), params: { ticket_membership_level: window.merge(perk_ids: [ seat.id ]) }
      expect(club.reload.perk_words).to include("A seat held until 15 minutes before")
      expect(club.perk_words).not_to include("A drink at every show")
      expect(maya.reload.perk_words).to eq([ "A drink at every show" ])

      # Another organization's level isn't found.
      theirs = create(:organization, :pro).ticket_membership_levels.create!(name: "Theirs")
      patch manage_ticket_membership_level_path(theirs), params: { ticket_membership_level: window }
      expect(response).to have_http_status(:not_found)
    end
  end

  describe "Perks" do
    let!(:club) { org.ticket_membership_levels.create!(name: "Garter Club", price_cents: 12_000, status: "on_sale", position: 1) }
    let!(:inner) { org.ticket_membership_levels.create!(name: "Inner Circle", price_cents: 30_000, status: "on_sale", position: 2) }

    it "adds, changes, moves, and removes the organization's own perks, one list for every level" do
      get manage_ticket_membership_perks_path
      expect(response.body).to include("No perks of your own yet", "+ Add a perk")

      post manage_ticket_membership_perks_path, params: { ticket_membership_perk: { name: "  A drink at  every show " } }
      post manage_ticket_membership_perks_path, params: { ticket_membership_perk: { name: "Two guest tickets each year" } }
      drink, guests = org.ticket_membership_perks.in_order.to_a
      expect(drink.name).to eq("A drink at every show")
      post manage_ticket_membership_perks_path, params: { ticket_membership_perk: { name: "a drink at every show" } }
      expect(flash[:alert]).to eq("a drink at every show is already on your list of perks.")
      post manage_ticket_membership_perks_path, params: { ticket_membership_perk: { name: " " } }
      expect(flash[:alert]).to eq("Enter the perk, in your words.")

      club.level_perks.create!(perk: drink)
      inner.level_perks.create!(perk: drink)
      inner.level_perks.create!(perk: guests)
      get manage_ticket_membership_perks_path
      page = Nokogiri::HTML(response.body)
      expect(page.at_css("[data-perk-row='#{drink.id}']").text).to include("A drink at every show", "Garter Club and Inner Circle")
      expect(page.css("[data-perk-row] [data-row-actions]").size).to eq(2)
      expect(response.body).to include("comes off Garter Club and Inner Circle and off your members page")

      patch manage_ticket_membership_perks_order_path, params: { perks: { "0" => { id: guests.id, position: 0 }, "1" => { id: drink.id, position: 1 } } }
      expect(inner.reload.extras_list).to eq([ "Two guest tickets each year", "A drink at every show" ])

      patch manage_ticket_membership_perk_path(drink), params: { ticket_membership_perk: { name: "A drink at every show, on us" } }
      expect(club.reload.perk_words).to eq([ "A drink at every show, on us" ])
      expect(club.extras).to eq("A drink at every show, on us")

      delete manage_ticket_membership_perk_path(drink)
      expect(flash[:notice]).to eq("A drink at every show, on us removed.")
      expect(club.reload.perk_words).to be_empty
      expect(inner.reload.perk_words).to eq([ "Two guest tickets each year" ])
    end

    it "lists a level's own perks on the members page" do
      perk = org.ticket_membership_perks.create!(name: "Your name in every program", position: 1)
      club.level_perks.create!(perk: perk)
      reset!
      get tickets_members_path(org: "starsandgarters")
      expect(response.body).to include("Garter Club", "Your name in every program")
    end
  end
end
