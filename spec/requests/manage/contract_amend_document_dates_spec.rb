# frozen_string_literal: true

require "rails_helper"

# The document a counterparty is asked to sign after an amendment must
# describe the schedule as amended. Amendments edit the contract's space
# rentals and payments — never the creation wizard's draft bookings — so a
# document built from the draft would send the original dates back out.
RSpec.describe "Amended contract documents carry the amended dates", type: :request do
  let(:password) { "Password123!" }
  let(:owner) { create(:user, password: password) }
  let!(:org) { create(:organization, :pro, owner: owner) }
  let!(:owner_role) { create(:organization_role, :manager, user: owner, organization: org) }
  let!(:location) { create(:location, organization: org) }
  let!(:template) do
    org.contract_templates.create!(name: "Residency", content: "<p>Deal for {{production_name}}</p>{{license_schedule}}")
  end
  let!(:production) { create(:production, organization: org, production_type: "third_party", name: "Random Memory") }
  let(:original_at) { Time.zone.local(2026, 10, 2, 20, 0) }
  let(:moved_at) { Time.zone.local(2026, 10, 9, 20, 0) }
  let(:added_at) { Time.zone.local(2026, 11, 6, 20, 0) }
  let!(:contract) do
    create(:contract, :active, organization: org, production: production, contractor_name: "Quinn James",
                               signing_mode: :esign, contract_template: template,
                               contract_start_date: original_at.to_date, contract_end_date: original_at.to_date,
                               draft_data: { "bookings" => [ { "location_id" => location.id, "starts_at" => original_at.iso8601, "duration" => "2" } ] })
  end
  let!(:rental) do
    contract.space_rentals.create!(location: location, starts_at: original_at, ends_at: original_at + 2.hours, confirmed: true)
  end
  let!(:show) { production.shows.create!(date_and_time: original_at, duration_minutes: 120, location: location, space_rental: rental) }

  before do
    post handle_signin_path, params: { email_address: owner.email_address, password: password }
    contract.sign_by_org!(signer_name: "Tim", signed_by: owner, request: nil)
    contract.send_for_signature!
    contract.execute_by_signature!(signer_name: "Quinn", signer_email: "q@example.com",
                                   request: double(remote_ip: "1.2.3.4", user_agent: "rspec"))
    contract.reload
  end

  it "starts from a document that names the booked date" do
    expect(contract.current_version.content_snapshot).to include("Fri Oct 2, 2026")
  end

  describe "changing the deal (re-signature)" do
    it "puts the added date on the document and drops the removed one, without touching the live contract" do
      contract.update_amend_data(
        "removed_rental_ids" => [ rental.id ],
        "new_bookings" => [ { "location_id" => location.id, "starts_at" => added_at.iso8601, "duration" => "2" } ]
      )

      post apply_amendments_manage_contract_path(contract), params: { requires_signature: "1" }

      document = contract.reload.current_version.content_snapshot
      expect(document).to include("Fri Nov 6, 2026")
      expect(document).not_to include("Fri Oct 2, 2026")
      # The proposal isn't in force yet: the live schedule is unchanged.
      expect(contract.space_rentals.pluck(:starts_at)).to eq([ original_at ])
    end

    it "shortens the term when the last night is dropped, and states it in the deal terms" do
      plain = org.contract_templates.create!(name: "Plain", content: "<p>Deal for {{production_name}}</p>")
      contract.update!(contract_template: plain)
      later = contract.space_rentals.create!(location: location, starts_at: added_at, ends_at: added_at + 2.hours, confirmed: true)
      contract.update!(contract_end_date: added_at.to_date)

      contract.update_amend_data("removed_rental_ids" => [ later.id ])
      post apply_amendments_manage_contract_path(contract), params: { requires_signature: "1" }

      document = contract.reload.current_version.content_snapshot
      expect(document).to include("<strong>Term:</strong> October 2, 2026 – October 2, 2026")
    end
  end

  # Tim, 2026-11-30: an amendment adding dates listed the October night as
  # "$215.00", what it came to, beside the dates still to come.
  describe "a date that's already settled" do
    before do
      create(:contract_payment, :paid, contract: contract, show: show, amount: 215, due_date: original_at.to_date)
      contract.update_amend_data(
        "new_bookings" => [ { "location_id" => location.id, "starts_at" => added_at.iso8601, "duration" => "2" } ]
      )
      post apply_amendments_manage_contract_path(contract), params: { requires_signature: "1" }
    end

    it "stays on the document as Settled, without what it came to" do
      document = contract.reload.current_version.content_snapshot

      expect(document).to include("Fri Oct 2, 2026")
      expect(document).to include("Settled")
      expect(document).not_to include("$215")
      expect(document).to include("Fri Nov 6, 2026")
    end
  end

  describe "changing the dates, then re-signing" do
    it "renders the moved date, not the one the wizard wrote down" do
      post apply_amend_dates_manage_contract_path(contract),
           params: { dates: { rental.id.to_s => { action: "move", starts_at: moved_at.iso8601 } } }
      contract.reload

      html = contract.render_signable_document.to_s
      expect(html).to include("Fri Oct 9, 2026")
      expect(html).not_to include("Fri Oct 2, 2026")
    end
  end

  # Tim, 2026-12-16: a 60/40 split, amended to add four dates, went to Prepare
  # with "$75.00" as each new date's rent. It was Booth Tech, 3 hours at $25.
  describe "a ticket split with a service and a rehearsal" do
    let(:rehearsal_at) { Time.zone.local(2026, 11, 5, 18, 0) }
    let(:config) do
      { "settlement_basis" => "revenue_share", "revenue_our_share" => "60", "revenue_source" => "ticket_sales", "who_sells_tickets" => "org",
        "event_rates" => [ { "event_type" => "rehearsal", "unit" => "hourly", "amount" => 24.0, "direction" => "incoming", "settlement" => "payout_deduction" } ] }
    end
    let(:booth_tech) do
      { "name" => "Booth Tech", "unit" => "hourly", "unit_price" => 25.0, "direction" => "incoming", "settlement" => "payout_deduction", "per_event" => true,
        "events" => [ { "starts_at" => added_at.iso8601, "hours" => 3.0 } ] }
    end

    def rents(document)
      table = Nokogiri::HTML(document).css("table").find { |t| t.css("th").map(&:text).include?("Rent") }
      table.css("tbody tr").to_h { |row| [ row.css("td").first.text, row.css("td").last.text ] }
    end

    def amend(extra = {})
      contract.update!(draft_data: contract.draft_data.merge("payment_structure" => "revenue_share", "payment_config" => config))
      contract.update_amend_data({
        "payment_structure" => "revenue_share", "payment_config" => config,
        "new_bookings" => [
          { "location_id" => location.id, "starts_at" => rehearsal_at.iso8601, "duration" => "2", "event_type" => "rehearsal" },
          { "location_id" => location.id, "starts_at" => added_at.iso8601, "duration" => "3", "event_type" => "show" }
        ],
        "services" => [ booth_tech ],
        "payments" => [ { "amount" => 0, "amount_tbd" => true, "due_date" => added_at.to_date.iso8601, "direction" => "outgoing", "description" => "Nov 6 — 40% to them" } ]
      }.merge(extra))
      post apply_amendments_manage_contract_path(contract), params: { requires_signature: "1" }
      contract.reload.current_version.content_snapshot
    end

    it "states the share as the show's rent and the rehearsal's own charge as the rehearsal's" do
      document = amend

      expect(rents(document)).to eq("Fri Oct 2, 2026" => "60% of ticket sales", "Thu Nov 5, 2026" => "$48.00", "Fri Nov 6, 2026" => "60% of ticket sales")
      expect(document).to include("Rehearsal")
      expect(document).not_to include("$75.00")
      expect(document).not_to include("Payment schedule")
    end

    it "gives a date its own share" do
      document = amend("date_terms" => { added_at.iso8601 => { "share" => 70.0 } })

      expect(rents(document)).to include("Fri Oct 2, 2026" => "60% of ticket sales", "Fri Nov 6, 2026" => "70% of ticket sales")
    end

    it "lists a payment added by hand on a show's date under the dates, not as its rent" do
      document = amend("payments" => [ { "amount" => 120, "due_date" => added_at.to_date.iso8601, "direction" => "incoming", "description" => "Set storage", "extra" => true } ])

      expect(rents(document)["Fri Nov 6, 2026"]).to eq("60% of ticket sales")
      expect(document).to include("Payment schedule", "Set storage", "$120.00")
    end
  end

  it "leaves a service out of a per-event fee's rent" do
    config = { "settlement_basis" => "flat", "per_event_amount" => "300", "per_event_direction" => "incoming", "per_event_timing" => "per_event" }
    contract.update!(draft_data: contract.draft_data.merge("payment_structure" => "per_event", "payment_config" => config))
    payment = contract.contract_payments.create!(description: "Oct 2 event", amount: 300, direction: "incoming", due_date: original_at.to_date, show: show)
    contract.update_draft_step(:services, [ { "name" => "Booth Tech", "unit" => "flat", "unit_price" => 50.0, "direction" => "incoming", "per_event" => true, "events" => [ { "starts_at" => original_at.iso8601 } ] } ])
    contract.bill_services!(contract.draft_services)

    expect(payment.reload.amount).to eq(350)
    expect(contract.reload.render_signable_document).to include("$300.00")
    expect(contract.render_signable_document).not_to include("$350.00")
  end
end
