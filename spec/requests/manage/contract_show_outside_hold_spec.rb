# frozen_string_literal: true

require "rails_helper"

# A show that ends after its space is held can't be put on the calendar. The
# wizard took one (held 6:00 to 8:00 PM, the show until 9:00 PM), both sides
# signed, and the contract never became active, with nothing telling anyone
# (Arachne/Athena, 2026-12-30).
RSpec.describe "A contract date whose show runs outside its hold", type: :request do
  let(:password) { "Password123!" }
  let(:owner) { create(:user, password: password) }
  let!(:org) { create(:organization, :pro, owner: owner) }
  let!(:owner_role) { create(:organization_role, :manager, user: owner, organization: org) }
  let!(:location) { create(:location, organization: org) }
  let(:day) { 10.days.from_now.to_date }
  let(:late_show) do
    { "location_id" => location.id, "starts_at" => "#{day}T18:00", "duration" => "2", "event_type" => "show",
      "event_starts_at" => "#{day}T19:00", "event_ends_at" => "#{day}T21:00" }
  end
  let!(:contract) do
    create(:contract, organization: org, status: :draft, wizard_step: 2, production_name: "Arachne",
                      contract_start_date: day, contract_end_date: day, draft_data: {})
  end

  before { post handle_signin_path, params: { email_address: owner.email_address, password: password } }

  def save_dates(rule)
    post manage_bookings_contract_wizard_path(contract),
         params: { booking_mode: "single", booking_rules_json: [ rule.merge("mode" => "single") ].to_json }
  end

  it "the wizard's dates step refuses it and says why" do
    save_dates(late_show)

    expect(response).to redirect_to(manage_bookings_contract_wizard_path(contract))
    expect(flash[:alert]).to include("ends at 9:00 PM", "held only until 8:00 PM")
    expect(contract.reload.draft_bookings).to be_empty
    expect(contract.draft_booking_rules["rules"].size).to eq(1)
  end

  it "the wizard's dates step takes a show that fits its hold" do
    save_dates(late_show.merge("duration" => "3"))

    expect(response).to redirect_to(manage_tickets_contract_wizard_path(contract))
    expect(contract.reload.draft_bookings.size).to eq(1)
  end

  it "says a show that starts before its hold" do
    words = contract.show_outside_hold_words([ late_show.merge("event_starts_at" => "#{day}T17:00", "event_ends_at" => "#{day}T19:00") ])

    expect(words).to include("starts at 5:00 PM", "held from 6:00 PM")
  end

  context "signed by both sides and still a draft" do
    before do
      contract.update!(signing_mode: :esign, signing_state: :executed, executed_at: Time.current,
                       draft_data: { "bookings" => [ late_show.merge("starts_at" => "#{day}T18:00:00-06:00") ] })
    end

    it "leads To do with a badge that says so" do
      get manage_contracts_path

      expect(response.body).to include("Signed, dates not on the calendar")
    end

    it "says why on the contract's page, with a way to try again" do
      get manage_contract_path(contract)

      expect(response.body).to include("Signed by both sides, but its dates are not on the calendar")
      expect(response.body).to include("held only until 8:00 PM")
      expect(response.body).to include("Put the dates on the calendar")
    end
  end
end
