# frozen_string_literal: true

require "rails_helper"

# Sales tax on a nonprofit's tickets (1.6): one question for the whole box
# office, and a production's or a date's own exemption while the answer is
# "Some dates are exempt and some are not".
RSpec.describe "Sales tax on a nonprofit's tickets", type: :request do
  let(:password) { "Password123!" }
  let(:owner) { create(:user, password: password) }
  let(:org) { create(:organization, :pro, owner: owner) }
  let(:listing) { create(:ticket_listing, organization: org) }
  let!(:tier) { listing.ticket_tiers.create!(name: "General", price_cents: 2_000) }
  # Read afresh: the organization in hand keeps the box office it first read.
  def exemption = TicketTaxExemption.new(Organization.find(org.id))

  def sign_in
    create(:organization_role, :manager, user: owner, organization: org)
    post handle_signin_path, params: { email_address: owner.email_address, password: password }
    get manage_path
  end

  def nonprofit!
    org.nonprofit_status.answer!(true, by: owner, details: { kind: "c3" })
  end

  def tax_cents = TaxCalculator.for_ticket(TicketListing.find(listing.id), tier, 2_000).tax_cents

  before { TicketTaxSetting.save!(org, name: "Sales tax", percent: "10", mode: "added") }

  it "is a nonprofit's page only" do
    sign_in
    get manage_ticket_tax_exemption_path
    expect(response).to have_http_status(:redirect)
    get manage_ticket_taxes_path
    expect(response.body).not_to include(manage_ticket_tax_exemption_path)

    nonprofit!
    get manage_ticket_taxes_path
    expect(response.body).to include(manage_ticket_tax_exemption_path)
    get manage_ticket_tax_exemption_path
    expect(response).to have_http_status(:ok)
    page = Nokogiri::HTML(response.body)
    expect(page.at_css("#tax-answer-none")["checked"]).to be_present
    expect(page.text).to include("Do you collect sales tax on tickets?", "10% sales tax, added at checkout.", "Your state decides this, not CocoScout.")
  end

  it "takes the tax off every ticket when every sale is exempt, and puts it back" do
    nonprofit!
    sign_in
    expect(tax_cents).to eq(200)

    patch manage_ticket_tax_exemption_path, params: { answer: "all", reason: TicketTaxExemption::REASONS.first }
    expect(flash[:notice]).to include("No sales tax is charged on your tickets")
    expect(exemption).to be_all
    expect(exemption.reason).to eq(TicketTaxExemption::REASONS.first)
    expect(tax_cents).to eq(0)

    get manage_ticket_tax_exemption_path
    expect(Nokogiri::HTML(response.body).at_css("[data-what-happens]").text).to include("No tax line at checkout or while working the door.")
    get manage_ticketing_settings_section_path(section: "tax")
    expect(response.body).to include("exempt")

    patch manage_ticket_tax_exemption_path, params: { answer: "none" }
    expect(exemption.answer).to eq("none")
    expect(tax_cents).to eq(200)
    expect(TicketTaxSetting.current(org).percent).to eq("10")
  end

  it "keeps a reason the organization typed" do
    nonprofit!
    sign_in
    patch manage_ticket_tax_exemption_path, params: { answer: "all", reason: "other", other_reason: "  Admissions to a school's  events are exempt " }
    expect(exemption.reason).to eq("Admissions to a school's events are exempt")

    patch manage_ticket_tax_exemption_path, params: { answer: "all", reason: "other", other_reason: "" }
    expect(flash[:alert]).to include("Choose why")
  end

  it "lets a production or a date say it is exempt only while some dates are" do
    nonprofit!
    sign_in
    patch manage_ticket_tax_exemption_scope_path, params: { scope_type: "Production", scope_id: listing.production_id, exempt: "1", reason: TicketTaxExemption::REASONS.first }
    expect(org.tax_rules.where(scope_type: "Production")).to be_empty
    expect(tax_cents).to eq(200)

    patch manage_ticket_tax_exemption_path, params: { answer: "some" }
    get manage_edit_production_ticketing_path(listing.production, section: "fees")
    expect(response.body).to include("are exempt from sales tax")

    patch manage_ticket_tax_exemption_scope_path, params: { scope_type: "Production", scope_id: listing.production_id, exempt: "1", reason: TicketTaxExemption::REASONS.first }
    expect(flash[:notice]).to include("are exempt from sales tax")
    expect(tax_cents).to eq(0)
    get manage_edit_ticket_listing_path(listing, section: "fees")
    expect(response.body).to include("That covers this date.")

    patch manage_ticket_tax_exemption_scope_path, params: { scope_type: "Production", scope_id: listing.production_id, exempt: "0" }
    expect(tax_cents).to eq(200)

    patch manage_ticket_tax_exemption_scope_path, params: { scope_type: "TicketListing", scope_id: listing.id, exempt: "1", reason: TicketTaxExemption::REASONS.last }
    expect(tax_cents).to eq(0)

    # Going back to Yes takes every production's and date's exemption with it.
    patch manage_ticket_tax_exemption_path, params: { answer: "none" }
    expect(org.tax_rules.where.not(scope_type: nil)).to be_empty
    expect(tax_cents).to eq(200)
  end

  it "never shows the question to an organization that is not a nonprofit" do
    sign_in
    get manage_ticketing_settings_section_path(section: "tax")
    expect(response.body).not_to include("Our ticket sales are exempt", "Some dates are exempt")
    get manage_edit_production_ticketing_path(listing.production, section: "fees")
    expect(response.body).not_to include("data-scope-exemption")
  end

  describe "the certificate's reminder" do
    include ActiveSupport::Testing::TimeHelpers

    it "notifies the owner once, sixty days before the certificate's last day" do
      nonprofit!
      org.nonprofit_profile.update!(exemption_state: "FL", exemption_number: "85-8012", exemption_expires_on: Date.new(2027, 3, 31))

      travel_to(Time.zone.local(2027, 1, 15, 9)) { expect { NonprofitCertificateReminderJob.perform_now }.not_to change(Notification, :count) }
      travel_to(Time.zone.local(2027, 2, 1, 9)) do
        expect { NonprofitCertificateReminderJob.perform_now }.to change { Notification.where(user: owner).count }.by(1)
        expect { NonprofitCertificateReminderJob.perform_now }.not_to change(Notification, :count)
      end
      expect(Notification.where(user: owner).last.title.to_s + Notification.where(user: owner).last.attributes.values.join(" ")).to include("March 31, 2027")

      # A renewed certificate is reminded about when its own time comes.
      org.nonprofit_profile.update!(exemption_expires_on: Date.new(2029, 3, 31))
      travel_to(Time.zone.local(2029, 2, 15, 9)) { expect { NonprofitCertificateReminderJob.perform_now }.to change { Notification.where(user: owner).count }.by(1) }
    end
  end
end
