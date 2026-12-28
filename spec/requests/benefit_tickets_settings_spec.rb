# frozen_string_literal: true

require "rails_helper"

# Benefit tickets, as a manager sets them (1.6, Nonprofits): the box office
# allows them in Fees and taxes, a row only a nonprofit sees, off by
# default. With it enabled, a ticket type's window gains one very small
# link; with it off, nothing about donations is in the window.
RSpec.describe "Benefit tickets settings", type: :request do
  let(:password) { "Password123!" }
  let(:owner) { create(:user, password: password) }
  let(:org) { create(:organization, :pro, name: "Riverside Players", owner: owner) }
  let!(:role) { create(:organization_role, :manager, user: owner, organization: org) }
  let!(:profile) { TicketingProfile.for(org).tap { |p| p.update!(enabled: true, slug: "riverside-players") } }
  let(:production) { create(:production, organization: org, name: "Fall gala") }
  let!(:setup) { ProductionTicketing.create!(production: production, organization: org, enabled: true) }
  let!(:seat) { setup.ticket_tiers.create!(name: "Gala seat", price_cents: 15_000, quantity: 120, position: 0) }
  let!(:show) { create(:show, production: production, date_and_time: 10.days.from_now.change(hour: 19)) }
  let(:tickets_url) { manage_update_production_ticketing_path(production, section: "tickets") }

  def doc = Nokogiri::HTML(response.body)

  def nonprofit!
    org.nonprofit_status.answer!(true, by: owner, details: { kind: "c3" }, payer: { legal_name: "Riverside Players, Inc.", ein: "364471902" })
  end

  before do
    ProductionTicketingDates.sync!(setup)
    post handle_signin_path, params: { email_address: owner.email_address, password: password }
    get manage_path
  end

  it "shows no row to an organization that is not a nonprofit, and saves nothing for one" do
    get manage_ticketing_settings_section_path(section: "tax")
    card = doc.at_css("[data-settings-card='pricing']")
    expect(card.css("[data-pricing-way]").map { |row| row["data-pricing-way"] }).to eq(%w[fixed pay_what_you_can])
    expect(card.text).not_to include("Benefit tickets")

    patch manage_ticketing_settings_pricing_path, params: { ticketing_profile: { pwyc_enabled: "0", benefit_tickets_enabled: "1" } }
    expect(profile.reload.benefit_tickets_enabled).to be(false)

    get manage_edit_production_ticketing_path(production, section: "tickets")
    expect(response.body).not_to include("Part of this price is a donation")
  end

  it "is off for a nonprofit until it is enabled, with what receipts will say" do
    nonprofit!
    get manage_ticketing_settings_section_path(section: "tax")
    row = doc.at_css("[data-pricing-way='benefit_tickets']")
    expect(row.at_css("input[type=checkbox]")["checked"]).to be_nil
    expect(row.text.squish).to include("Benefit tickets", "for a gala or a benefit",
                                       "Receipts will say: Riverside Players, Inc. is a 501(c)(3) organization, EIN 36-4471902.")
    get manage_edit_production_ticketing_path(production, section: "tickets")
    expect(response.body).not_to include("Part of this price is a donation")

    patch manage_ticketing_settings_pricing_path, params: { ticketing_profile: { pwyc_enabled: "0", benefit_tickets_enabled: "1" } }
    expect(profile.reload.benefit_tickets_enabled).to be(true)
    expect(flash[:notice]).to eq("Saved. Tickets are priced at a fixed price. A fixed-price ticket type can say that part of its price is a donation.")
  end

  it "adds one very small link to a ticket type's window, and the type says what part is a donation once it is saved" do
    nonprofit!
    profile.update!(benefit_tickets_enabled: true)
    get manage_edit_production_ticketing_path(production, section: "tickets")
    window = doc.at_css("#type-window-#{seat.id}")
    expect(window.at_css("[data-benefit-ticket-target='link']").text).to eq("Part of this price is a donation")
    expect(window.at_css("[data-benefit-box]")["class"]).to include("hidden")
    expect(doc.at_css("[data-benefit-mark]")).to be_nil

    patch tickets_url, params: { production_ticketing: { ticket_tiers_attributes: {
      "0" => { id: seat.id, name: "Gala seat", price: "150.00", quantity: "120", sells_at: "everywhere", description: "Dinner at 6:00, the show at 8:00", benefit_value: "40.00" }
    } } }
    expect(seat.reload.benefit_value_cents).to eq(4_000)
    # Each date's copy has it too, so its tickets are sold with it.
    expect(TicketListing.find_by!(show: show).ticket_tiers.sole.benefit_value_cents).to eq(4_000)

    get manage_edit_production_ticketing_path(production, section: "tickets")
    expect(doc.at_css("[data-type-row='#{seat.id}'] [data-benefit-mark]").text).to eq("$110.00 is a donation")
    window = doc.at_css("#type-window-#{seat.id}")
    expect(window.at_css("[data-benefit-box]")["class"]).not_to include("hidden")
    expect(window.at_css("[data-benefit-box]").text.squish).to include("So $110.00 of each ticket is a donation.")

    # "Take this off" sends the value empty.
    patch tickets_url, params: { production_ticketing: { ticket_tiers_attributes: {
      "0" => { id: seat.id, name: "Gala seat", price: "150.00", quantity: "120", sells_at: "everywhere", description: "", benefit_value: "" }
    } } }
    expect(seat.reload.benefit_value_cents).to be_nil
  end

  it "refuses a value that leaves no donation" do
    nonprofit!
    profile.update!(benefit_tickets_enabled: true)
    patch tickets_url, params: { production_ticketing: { ticket_tiers_attributes: {
      "0" => { id: seat.id, name: "Gala seat", price: "150.00", quantity: "120", sells_at: "everywhere", description: "", benefit_value: "150.00" }
    } } }
    expect(seat.reload.benefit_value_cents).to be_nil
    expect(response.body + flash[:alert].to_s).to include("has to be less than the price")
  end

  it "hides the mark and the box while it is off, and keeps the value for when it is enabled again" do
    nonprofit!
    seat.update!(benefit_value_cents: 4_000)
    get manage_edit_production_ticketing_path(production, section: "tickets")
    expect(response.body).not_to include("is a donation")
    patch manage_ticketing_settings_pricing_path, params: { ticketing_profile: { pwyc_enabled: "0", benefit_tickets_enabled: "1" } }
    patch manage_ticketing_settings_pricing_path, params: { ticketing_profile: { pwyc_enabled: "0", benefit_tickets_enabled: "0" } }
    expect(flash[:notice]).to include("Benefit tickets are off: ticket types that had a donation part sell as plain tickets from now on.")
    expect(seat.reload.benefit_value_cents).to eq(4_000)
  end
end
