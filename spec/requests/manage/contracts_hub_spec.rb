# frozen_string_literal: true

require "rails_helper"

# The Contracts page is the whole book (Tim, 2026-12-11): a To do box when
# something needs the organization, then every contract, searchable, by Show
# (current, past, all), by the month it has dates in, as a list or as a
# timeline of its dates (one dot per date, never a bar for the run). All
# Contracts and Past Contracts were folded in; contract money is in Reports.
RSpec.describe "Manage::Contracts page", type: :request do
  let(:password) { "Password123!" }
  let(:owner) { create(:user, password: password) }
  let!(:org) { create(:organization, :pro, owner: owner) }
  let!(:owner_role) { create(:organization_role, :manager, user: owner, organization: org) }
  let!(:production) { create(:production, organization: org, production_type: "third_party") }

  before { post handle_signin_path, params: { email_address: owner.email_address, password: password } }

  # The list, below the search (To do above it lists drafts too).
  def book(body)
    body[body.index("Search productions, contractors, or emails")..]
  end

  def to_do_box(body)
    start = body.index("To do")
    start ? body[start, body.index("Search productions, contractors, or emails") - start] : ""
  end

  describe "To do" do
    let!(:old_active) do
      create(:contract, :active, organization: org, production: production, contractor_name: "Old Reliable",
                                 activated_at: 4.months.ago, contract_start_date: 2.weeks.from_now)
    end
    let!(:just_signed) do
      create(:contract, :active, organization: org, production: production, contractor_name: "Fresh Ink",
                                 signing_mode: :esign, activated_at: 3.days.ago, executed_at: 3.days.ago, signing_state: :executed)
    end
    let!(:out_for_signature) do
      create(:contract, organization: org, production: production, contractor_name: "Waiting Room",
                        signing_mode: :esign, signing_state: :out_for_signature)
    end
    let!(:draft) { create(:contract, organization: org, production: production, contractor_name: "Half Baked") }

    it "lists only what needs doing; a contract signed lately has a badge on its row instead" do
      get manage_contracts_path
      expect(response).to have_http_status(:ok)

      box = to_do_box(response.body)
      expect(box).to include("Waiting Room").and include("Out for signature")
      expect(box).to include("Half Baked")
      expect(box).not_to include("Fresh Ink")
      expect(box).not_to include("Old Reliable")
      expect(box.index("Waiting Room")).to be < box.index("Half Baked")

      # The list below carries every current contract, the new one badged.
      expect(response.body).to include("Fresh Ink").and include("Signed 3 days ago")
      expect(response.body).to include("Old Reliable")
      expect(response.body).not_to include("In motion")
    end

    it "leads with a contract that has a payment overdue, whatever month it fell in" do
      old_active.contract_payments.create!(description: "Rent", amount: 500, direction: "incoming", due_date: 3.months.ago.to_date)
      old_active.contract_payments.create!(description: "Rent", amount: 500, direction: "incoming", due_date: 2.months.ago.to_date)
      old_active.contract_payments.create!(description: "Rent", amount: 500, direction: "incoming", due_date: 1.month.from_now.to_date)

      get manage_contracts_path
      box = to_do_box(response.body)
      expect(box).to include("Old Reliable").and include("2 incoming payments overdue")
      expect(box).to include("$1,000.00")
      expect(box.index("Old Reliable")).to be < box.index("Waiting Room")
    end

    context "when an overdue payment is already in a payout run" do
      let(:payee) { create(:person) }

      def stage_in_run!(payment, status:)
        batch = PayoutBatch.create!(organization: org, status: status, kind: "performer")
        item = batch.items.create!(payee: payee, amount_cents: (payment.amount.to_f * 100).round)
        batch.payout_contributions.create!(source: payment, payout_batch_item: item, payee: payee,
                                           amount_cents: item.amount_cents, label: "Settlement")
        batch
      end

      it "leaves a payout in flight out of To do and says so on the contract's row" do
        overdue = old_active.contract_payments.create!(description: "Settlement", amount: 400,
                                                       direction: "outgoing", due_date: 1.week.ago.to_date)
        stage_in_run!(overdue, status: "funded")

        get manage_contracts_path
        expect(to_do_box(response.body)).not_to include("Old Reliable")
        expect(response.body).to include("payout in flight")
        expect(response.body).not_to include("Payout overdue")
      end

      it "says it's in a draft run when the run hasn't gone out yet" do
        overdue = old_active.contract_payments.create!(description: "Settlement", amount: 400,
                                                       direction: "outgoing", due_date: 1.week.ago.to_date)
        stage_in_run!(overdue, status: "draft")

        get manage_contracts_path
        expect(to_do_box(response.body)).to include("Payout staged in a draft run")
        expect(response.body).not_to include("Payout overdue")
      end

      it "still calls it overdue when the run failed" do
        overdue = old_active.contract_payments.create!(description: "Settlement", amount: 400,
                                                       direction: "outgoing", due_date: 1.week.ago.to_date)
        stage_in_run!(overdue, status: "failed")

        get manage_contracts_path
        expect(to_do_box(response.body)).to include("Payout overdue")
      end

      it "chases the payment that isn't in a run, and counts only that one" do
        in_run = old_active.contract_payments.create!(description: "Settlement", amount: 400,
                                                      direction: "outgoing", due_date: 2.weeks.ago.to_date)
        old_active.contract_payments.create!(description: "Rent", amount: 750, direction: "incoming",
                                             due_date: 1.week.ago.to_date)
        stage_in_run!(in_run, status: "processing")

        get manage_contracts_path
        box = to_do_box(response.body)
        expect(box).to include("Incoming payment overdue")
        expect(box).not_to include("2 incoming payments overdue")
        expect(box).to include("$750.00")
      end
    end

    it "shows an amendment waiting on a signature" do
      template = org.contract_templates.create!(name: "T", content: "<p>{{production_name}}</p>")
      old_active.update!(signing_mode: :esign, contract_template: template)
      old_active.sign_by_org!(signer_name: "Tim", signed_by: owner, request: nil)
      old_active.send_for_signature!
      old_active.execute_by_signature!(signer_name: "Q", signer_email: "q@example.com", request: double(remote_ip: "1.1.1.1", user_agent: "rspec"))
      old_active.update!(activated_at: 4.months.ago, executed_at: 4.months.ago)
      old_active.contract_versions.update_all(executed_at: 4.months.ago)
      old_active.update_amend_data("production_name" => "Renamed")
      post apply_amendments_manage_contract_path(old_active), params: { requires_signature: "1" }

      get manage_contracts_path
      expect(to_do_box(response.body)).to include("Old Reliable").and include("Amendment ready to send")
    end

    it "draws no To do box when nothing needs doing" do
      [ just_signed, out_for_signature, draft ].each(&:destroy!)
      get manage_contracts_path
      expect(response.body).not_to include("To do")
      expect(response.body).to include("Old Reliable")
    end
  end

  describe "the list" do
    let(:location) { create(:location, organization: org) }
    let!(:later) { create(:contract, :active, organization: org, contractor_name: "Zed Venue", production_name: "Zebra Show", contract_start_date: 3.weeks.from_now) }
    let!(:sooner) { create(:contract, :active, organization: org, contractor_name: "Alpha Room", production_name: "Aardvark Night", contract_start_date: 1.week.from_now) }
    let!(:undated_draft) { create(:contract, organization: org, contractor_name: "Maybe Later", contract_start_date: nil) }
    let!(:past) { create(:contract, :completed, organization: org, contractor_name: "Done And Dusted", production_name: "Old Revue") }

    it "opens on current contracts by their next date, drafts without a date last, the production first" do
      get manage_contracts_path
      body = book(response.body)
      expect(body).to include("Current (3)").and include("Past (1)").and include("All (4)")
      expect(body.index("Aardvark Night")).to be < body.index("Zebra Show")
      expect(body.index("Zebra Show")).to be < body.index("Maybe Later")
      # The contractor sits under the production.
      expect(body.index("Aardvark Night")).to be < body.index("Alpha Room")
      expect(body).not_to include("Old Revue")
    end

    it "reads a contract by its dates, not its start and end" do
      create(:space_rental, contract: sooner, location: location, starts_at: 1.week.from_now.change(hour: 19), ends_at: 1.week.from_now.change(hour: 22))
      create(:space_rental, contract: sooner, location: location, starts_at: 5.weeks.from_now.change(hour: 19), ends_at: 5.weeks.from_now.change(hour: 22))

      get manage_contracts_path
      expect(response.body).to include("Next: #{1.week.from_now.to_date.strftime('%A, %B %-d')}")
      expect(response.body).to include(5.weeks.from_now.to_date.strftime("%B %-d"))
    end

    it "sorts by name when asked" do
      get manage_contracts_path(sort: "name")
      body = book(response.body)
      expect(body.index("Aardvark Night")).to be < body.index("Maybe Later")
      expect(body.index("Maybe Later")).to be < body.index("Zebra Show")
    end

    it "shows past contracts under Past" do
      get manage_contracts_path(show: "past")
      expect(response.body).to include("Old Revue")
      expect(response.body).not_to include("Zebra Show")
    end

    it "searches every contract, past ones too, by contractor or production" do
      get manage_contracts_path(q: "dusted")
      expect(response.body).to include("Old Revue")
      expect(response.body).not_to include("Zebra Show")

      get manage_contracts_path(q: "zebra")
      expect(response.body).to include("Zed Venue")
      expect(response.body).not_to include("Old Revue")
    end

    it "says when the other filter has what a search found" do
      get manage_contracts_path(q: "dusted", show: "current")
      expect(response.body).to include("No current contracts match")
      expect(response.body).to include("1 past contract does.")
    end

    it "finds the contracts with a date in a month, wherever they started" do
      month = 2.months.from_now.to_date.beginning_of_month
      night = month.change(day: 12).in_time_zone.change(hour: 20)
      create(:space_rental, contract: later, location: location, starts_at: night, ends_at: night + 2.hours)

      get manage_contracts_path(month: month.strftime("%Y-%m"))
      body = response.body
      expect(body).to include("Zebra Show")
      expect(body).not_to include("Aardvark Night")
      expect(body).to include("In #{month.strftime('%B')}").and include("#{month.strftime('%B')} 12")
    end
  end

  describe "the timeline" do
    let(:location) { create(:location, organization: org) }
    let!(:contract) { create(:contract, :active, organization: org, production: production, contractor_name: "Dot Maker") }

    it "draws a dot per date, colored by the kind of event, three months at a time" do
      soon = Date.current.beginning_of_month.next_month.change(day: 10).in_time_zone.change(hour: 20)
      rental = create(:space_rental, contract: contract, location: location, starts_at: soon, ends_at: soon + 2.hours)
      create(:show, production: production, space_rental: rental, date_and_time: soon, event_type: "workshop")
      far = (Date.current.beginning_of_month + 4.months).in_time_zone.change(hour: 20)
      create(:space_rental, contract: contract, location: location, starts_at: far, ends_at: far + 2.hours)

      get manage_contracts_path(view: "timeline")
      body = response.body
      expect(body).to include("Dot Maker")
      expect(body.scan(/data-tooltip-text="[^"]*Workshop/).size).to eq(1)
      expect(body).to include("bg-amber-500")
      expect(body).not_to include("This month")

      # Paged: the date four months out is on the next page, not this one.
      get manage_contracts_path(view: "timeline", from: (Date.current.beginning_of_month + 3.months).strftime("%Y-%m"))
      expect(response.body.scan(/data-tooltip-text="/).size).to eq(1)
      expect(response.body).to include("This month")
    end
  end

  describe "Reports" do
    it "has no card here: contract money is in Reports, where the old page now goes" do
      get manage_contracts_path
      expect(response.body).not_to include(reports_manage_contracts_path)
      expect(response.body).not_to include("Contract money this year")

      get reports_manage_contracts_path
      expect(response).to redirect_to(manage_report_contract_money_by_date_path)
    end
  end

  describe "the old pages" do
    it "sends All Contracts and Past Contracts to the list" do
      get all_manage_contracts_path(sort: "name")
      expect(response).to redirect_to(manage_contracts_path(show: "current", sort: "name"))
      get completed_manage_contracts_path
      expect(response).to redirect_to(manage_contracts_path(show: "past"))
    end
  end
end
