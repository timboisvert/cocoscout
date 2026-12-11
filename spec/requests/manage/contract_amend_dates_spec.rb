# frozen_string_literal: true

require "rails_helper"

# Changing dates is its own job. Nothing about the deal is regenerated, which
# is what stops a settled date from sprouting a second payment.
RSpec.describe "Contracts — change dates", type: :request do
  let(:password) { "Password123!" }
  let(:owner) { create(:user, password: password) }
  let!(:org) { create(:organization, :pro, owner: owner) }
  let!(:owner_role) { create(:organization_role, :manager, user: owner, organization: org) }
  let!(:location) { create(:location, organization: org) }
  let!(:production) { create(:production, organization: org, production_type: "third_party") }
  let!(:contract) { create(:contract, :active, organization: org, production: production) }

  let(:future) { 3.weeks.from_now.change(hour: 20) }

  def booked_date!(starts_at)
    rental = contract.space_rentals.create!(location: location, starts_at: starts_at,
                                            ends_at: starts_at + 2.hours, confirmed: true)
    show = production.shows.create!(date_and_time: starts_at, duration_minutes: 120,
                                    location: location, space_rental: rental)
    [ rental, show ]
  end

  before { post handle_signin_path, params: { email_address: owner.email_address, password: password } }

  it "offers the choice between changing dates and changing the deal" do
    get amend_choose_manage_contract_path(contract)

    expect(response.body).to include(">Dates<", amend_dates_manage_contract_path(contract))
    expect(response.body).to include(">The deal<", amend_bookings_manage_contract_path(contract))
  end

  describe "removing a future date" do
    it "takes the date and its pending payment, and nothing else" do
      rental, show = booked_date!(future)
      _other_rental, = booked_date!(future + 1.week)
      doomed = contract.contract_payments.create!(description: "Rent", amount: 200, direction: "incoming",
                                                  due_date: future.to_date, show_id: show.id)
      keeper = contract.contract_payments.create!(description: "Rent", amount: 200, direction: "incoming",
                                                  due_date: (future + 1.week).to_date)

      post apply_amend_dates_manage_contract_path(contract),
           params: { dates: { rental.id.to_s => { action: "remove" } } }

      expect(SpaceRental.exists?(rental.id)).to be(false)
      expect(Show.exists?(show.id)).to be(false)
      expect(ContractPayment.exists?(doomed.id)).to be(false)
      expect(ContractPayment.exists?(keeper.id)).to be(true)
    end
  end

  describe "removing a date that's already been paid" do
    it "cancels it instead of deleting, and leaves the money alone" do
      rental, show = booked_date!(2.weeks.ago.change(hour: 20))
      paid = contract.contract_payments.create!(description: "Settlement", amount: 63, direction: "outgoing",
                                                due_date: rental.starts_at.to_date, show_id: show.id,
                                                status: "paid", paid_date: Date.current)

      post apply_amend_dates_manage_contract_path(contract),
           params: { dates: { rental.id.to_s => { action: "remove" } } }

      expect(Show.find(show.id).canceled).to be(true)
      expect(paid.reload.status).to eq("paid")
      expect(flash[:notice]).to include("already settled")
    end

    # A cancelled date that keeps its booking holds the room against every other
    # event and still reads "Confirmed" on the contract, which is how removing a
    # date looked like it hadn't worked.
    it "still releases the room, and the cancelled show keeps its own times" do
      rental, show = booked_date!(2.weeks.ago.change(hour: 20))
      show.update!(duration_minutes: nil)
      contract.contract_payments.create!(description: "Settlement", amount: 63, direction: "outgoing",
                                         due_date: rental.starts_at.to_date, show_id: show.id,
                                         status: "paid", paid_date: Date.current)

      post apply_amend_dates_manage_contract_path(contract),
           params: { dates: { rental.id.to_s => { action: "remove" } } }

      expect(SpaceRental.exists?(rental.id)).to be(false)
      expect(show.reload.duration_minutes).to eq(120)
      expect(show.ends_at).to eq(show.date_and_time + 120.minutes)
    end
  end

  # A ShowFinancials row gets created just by opening a show's payout page. Read
  # as "settled", it made a future show with no money on it undeletable — the
  # date was merely cancelled and its room stayed booked.
  describe "a future date with an empty financials row" do
    it "deletes it outright, like any other unsettled date" do
      rental, show = booked_date!(future)
      show.create_show_financials!
      pending = contract.contract_payments.create!(description: "Rent", amount: 200, direction: "incoming",
                                                    due_date: future.to_date, show_id: show.id)

      post apply_amend_dates_manage_contract_path(contract),
           params: { dates: { rental.id.to_s => { action: "remove" } } }

      expect(SpaceRental.exists?(rental.id)).to be(false)
      expect(Show.exists?(show.id)).to be(false)
      expect(ContractPayment.exists?(pending.id)).to be(false)
      expect(flash[:notice]).not_to include("already settled")
    end

    it "but confirmed numbers still count as settled" do
      rental, show = booked_date!(future)
      show.create_show_financials!(ticket_revenue: 400, data_confirmed: true)

      post apply_amend_dates_manage_contract_path(contract),
           params: { dates: { rental.id.to_s => { action: "remove" } } }

      expect(Show.find(show.id).canceled).to be(true)
      expect(flash[:notice]).to include("already settled")
    end

    # Ticket sales reach the worksheet before the night: CocoScout fills its
    # own line from advance sales, and the theater types in what Ticket Tailor
    # sold. Neither is money moved on the contract; counting them settled
    # tonight's show while its payment was still pending, and locked it
    # against a late booth-tech fee (Tim, 2026-10-16).
    it "does not count ticket sales on the worksheet as settled, whoever sold them" do
      rental, show = booked_date!(future)
      financials = show.create_show_financials!(revenue_type: "ticket_sales")
      financials.ticket_sales_lines.create!(ticket_source: TicketSalesSync.source_for(org), tickets_sold: 3, amount: 60)
      financials.ticket_sales_lines.create!(ticket_source: org.ticket_sources.create!(name: "Ticket Tailor"), tickets_sold: 25, amount: 625)
      expect(financials.reload.ticket_revenue.to_f).to eq(685.0)
      contract.contract_payments.create!(description: "Oct 16 — 50% to them", amount: 342.5, direction: "outgoing",
                                         due_date: future.to_date, show_id: show.id)

      post apply_amend_dates_manage_contract_path(contract),
           params: { dates: { rental.id.to_s => { action: "remove" } } }

      expect(Show.exists?(show.id)).to be(false)
      expect(flash[:notice]).not_to include("already settled")
    end

    it "but performers paid off the night do" do
      rental, show = booked_date!(future)
      show.create_show_financials!(revenue_type: "ticket_sales", ticket_revenue: 400)
      create(:show_payout, :paid, show: show)

      post apply_amend_dates_manage_contract_path(contract),
           params: { dates: { rental.id.to_s => { action: "remove" } } }

      expect(Show.find(show.id).canceled).to be(true)
      expect(flash[:notice]).to include("already settled")
    end
  end

  describe "moving a date" do
    it "keeps the show, so its cast and staffing follow it" do
      rental, show = booked_date!(future)
      performer = create(:person)
      create(:show_person_role_assignment, show: show, assignable: performer)
      payment = contract.contract_payments.create!(description: "Rent", amount: 200, direction: "incoming",
                                                   due_date: future.to_date, show_id: show.id)
      new_time = future + 2.days

      post apply_amend_dates_manage_contract_path(contract),
           params: { dates: { rental.id.to_s => { action: "move", starts_at: new_time.strftime("%Y-%m-%dT%H:%M") } } }

      expect(show.reload.id).to eq(show.id)
      expect(show.date_and_time.to_date).to eq(new_time.to_date)
      expect(show.show_person_role_assignments.count).to eq(1)
      expect(payment.reload.due_date).to eq(new_time.to_date)
    end

    # The clocks go back on Nov 1: a shift worked out in seconds came to a
    # day short, so the payment landed Nov 2 for a show on Nov 3.
    it "moves the payment by calendar days across a clock change" do
      travel_to Time.zone.local(2026, 10, 11, 12) do
        nov1 = Time.zone.local(2026, 11, 1, 20)
        rental, show = booked_date!(nov1)
        payment = contract.contract_payments.create!(description: "Rent", amount: 200, direction: "incoming",
                                                     due_date: nov1.to_date, show_id: show.id)

        post apply_amend_dates_manage_contract_path(contract),
             params: { dates: { rental.id.to_s => { action: "move", starts_at: "2026-11-03T20:00" } } }

        expect(show.reload.date_and_time.to_date).to eq(Date.new(2026, 11, 3))
        expect(payment.reload.due_date).to eq(Date.new(2026, 11, 3))
      end
    end
  end

  describe "a date left alone" do
    it "is untouched" do
      rental, show = booked_date!(future)

      post apply_amend_dates_manage_contract_path(contract),
           params: { dates: { rental.id.to_s => { action: "keep" } } }

      expect(SpaceRental.exists?(rental.id)).to be(true)
      expect(Show.find(show.id).canceled).to be_falsey
    end
  end

  # The form GETs review first: the plan is shown back, nothing is touched,
  # and confirming posts the same params to apply.
  describe "reviewing before applying" do
    it "shows the plan without changing anything" do
      rental, show = booked_date!(future)
      moving, = booked_date!(future + 1.week)
      original_start = moving.starts_at
      pending = contract.contract_payments.create!(description: "Rent", amount: 200, direction: "incoming",
                                                   due_date: future.to_date, show_id: show.id)
      new_time = future + 3.weeks

      get review_amend_dates_manage_contract_path(contract),
           params: { dates: { rental.id.to_s => { action: "remove" },
                              moving.id.to_s => { action: "move", starts_at: new_time.strftime("%Y-%m-%dT%H:%M") } } }

      expect(response).to have_http_status(:ok)
      expect(response.body).to include("Dates to Remove")
      expect(response.body).to include("Dates to Move")
      expect(response.body).to include("1 pending payment")

      # Nothing applied yet.
      expect(SpaceRental.exists?(rental.id)).to be(true)
      expect(ContractPayment.exists?(pending.id)).to be(true)
      expect(moving.reload.starts_at).to eq(original_start)

      # Confirming re-posts the same params.
      expect(response.body).to include(%(name="dates[#{rental.id}][action]" value="remove"))
      expect(response.body).to include(%(name="dates[#{moving.id}][starts_at]" value="#{new_time.strftime("%Y-%m-%dT%H:%M")}"))
    end

    it "labels a settled date as a cancellation, not a removal" do
      rental, show = booked_date!(2.weeks.ago.change(hour: 20))
      contract.contract_payments.create!(description: "Settlement", amount: 63, direction: "outgoing",
                                         due_date: rental.starts_at.to_date, show_id: show.id,
                                         status: "paid", paid_date: Date.current)

      get review_amend_dates_manage_contract_path(contract),
           params: { dates: { rental.id.to_s => { action: "remove" } } }

      expect(response.body).to include("Settled Dates to Cancel")
      expect(response.body).not_to include("Dates to Remove")
      expect(Show.find(show.id).canceled).to be_falsey
    end

    it "bounces straight back when nothing would change" do
      rental, = booked_date!(future)

      get review_amend_dates_manage_contract_path(contract),
           params: { dates: { rental.id.to_s => { action: "keep" } } }

      expect(response).to redirect_to(amend_dates_manage_contract_path(contract))
      expect(flash[:notice]).to include("No date changes")
    end

    it "treats a move to the same time as no change" do
      rental, = booked_date!(future)

      get review_amend_dates_manage_contract_path(contract),
           params: { dates: { rental.id.to_s => { action: "move", starts_at: rental.starts_at.strftime("%Y-%m-%dT%H:%M") } } }

      expect(response).to redirect_to(amend_dates_manage_contract_path(contract))
    end
  end

  describe "cancelling the show itself" do
    it "drops the pending contract payment in the same action" do
      _rental, show = booked_date!(future)
      payment = contract.contract_payments.create!(description: "Rent", amount: 200, direction: "incoming",
                                                   due_date: future.to_date, show_id: show.id)

      patch manage_cancel_show_path(production, show), params: { scope: "this" }

      expect(show.reload.canceled).to be(true)
      expect(ContractPayment.exists?(payment.id)).to be(false)
      expect(flash[:notice]).to include("pending contract payment")
    end

    it "leaves a paid payment alone" do
      _rental, show = booked_date!(future)
      paid = contract.contract_payments.create!(description: "Rent", amount: 200, direction: "incoming",
                                                due_date: future.to_date, show_id: show.id,
                                                status: "paid", paid_date: Date.current)

      patch manage_cancel_show_path(production, show), params: { scope: "this" }

      expect(paid.reload.status).to eq("paid")
    end
  end

  # Review is a GET, so the plan fits in the address only if a row that
  # isn't moving sends nothing but its action: Puma stops at 10KB of query
  # and answers an empty 400 that Turbo shows as nothing (Tim, 2026-10-31,
  # a contract with a season of dates).
  describe "the Change dates form" do
    it "renders every row's move fields disabled, so a kept or removed date sends its action alone" do
      rental, = booked_date!(future)
      booked_date!(future + 1.week)

      get amend_dates_manage_contract_path(contract)

      page = Nokogiri::HTML(response.body)
      form = page.at_css("form[action$='/amend/dates/review']")
      expect(form["method"]).to eq("get")
      enabled = form.css("input:not([disabled]), select:not([disabled])").map { |f| f["name"] }.compact
      expect(enabled).to all(match(/\Adates\[\d+\]\[action\]\z/))
      disabled = form.css("input[disabled]").map { |f| f["name"] }
      expect(disabled).to include("dates[#{rental.id}][starts_at]", "dates[#{rental.id}][duration]",
                                  "dates[#{rental.id}][separate_event_time]", "dates[#{rental.id}][event_starts_at]")
    end

    # Tim, 2026-12-11: the rows didn't say which dates were rehearsals.
    it "names each date's kind of event, here and on the review" do
      rental, show = booked_date!(future)
      show.update!(event_type: "rehearsal")
      booked_date!(future + 1.week)

      get amend_dates_manage_contract_path(contract)
      expect(response.body).to include(">#{EventTypes.labels['rehearsal']}</span>", ">#{EventTypes.labels['show']}</span>")

      get review_amend_dates_manage_contract_path(contract), params: { dates: { rental.id.to_s => { action: "remove" } } }
      expect(response.body).to include(">#{EventTypes.labels['rehearsal']}</span>")
    end
  end
end
