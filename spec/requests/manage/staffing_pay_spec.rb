# frozen_string_literal: true

require "rails_helper"

RSpec.describe "Manage::Staffing::Pay", type: :request do
  include ActiveJob::TestHelper

  # Pay now, Pay the rest from my bank, and Pay remaining hand the run to
  # PayoutRunPayJob (PayoutRunPaying). These examples are about what the pass
  # does, so the job runs here; spec/requests/manage/payout_run_paying_spec.rb
  # covers the handing over and the page while it's being paid.
  def post_and_pay(path) = perform_enqueued_jobs(only: PayoutRunPayJob) { post path }
  let(:password) { "Password123!" }
  let(:owner) { create(:user, password: password) }
  let!(:org) { create(:organization, :pro, owner: owner, stripe_customer_id: "cus_1", funding_payment_method_id: "pm_1", funding_payment_method_type: "us_bank_account") }
  let!(:owner_role) { create(:organization_role, :manager, user: owner, organization: org) }
  let(:person) { create(:person, name: "Ready Rae", stripe_account_id: "acct_r", payouts_enabled: true) }
  let!(:member) { create(:organization_staff_member, organization: org, person: person, hourly_rate_cents: 2000) }

  before { post handle_signin_path, params: { email_address: owner.email_address, password: password } }

  it "lists only approved hours in the person's Hours modal" do
    pending = create(:staff_time_entry, organization: org, person: person)
    approved = create(:staff_time_entry, organization: org, person: person, approved_at: Time.current, approved_by: owner)

    get manage_staffing_pay_path
    expect(response).to have_http_status(:ok)
    expect(response.body).to include("pay-hours-modal-#{member.id}")
    expect(response.body).to include(%(data-entry-id="#{approved.id}"))
    expect(response.body).not_to include(%(data-entry-id="#{pending.id}"))
  end

  # Marking someone inactive hides them from the grid — approved hours they'd
  # already worked must not vanish with them.
  describe "inactive staff with approved, unpaid hours" do
    let(:gone) { create(:person, name: "Gone Gabi") }
    let!(:gone_member) { create(:organization_staff_member, organization: org, person: gone, hourly_rate_cents: 2000, archived_at: 1.day.ago) }

    it "nudges with their name and hours, and a button that reveals them" do
      create(:staff_time_entry, organization: org, person: gone, started_at: Time.current.change(hour: 18), ended_at: Time.current.change(hour: 21, min: 3), approved_at: Time.current, approved_by: owner)

      get manage_staffing_pay_path
      expect(response.body).to include("Hours still waiting")
      expect(response.body).to include("Gone Gabi · 3.05h")
      expect(response.body).to include(%(data-member-ids="#{gone_member.id}"))
      expect(response.body).to include("3.05h approved, unpaid")
    end

    it "stays quiet when their hours are paid, pending, or they're only excluded" do
      create(:staff_time_entry, organization: org, person: gone)
      create(:staff_time_entry, organization: org, person: gone, approved_at: Time.current, approved_by: owner, offline_paid_at: Time.current, paid_at: Time.current)
      salaried = create(:person, name: "Salaried Sam")
      create(:organization_staff_member, organization: org, person: salaried, excluded_from_pay: true)
      create(:staff_time_entry, organization: org, person: salaried, approved_at: Time.current, approved_by: owner)

      get manage_staffing_pay_path
      expect(response.body).not_to include("Hours still waiting")
    end
  end

  # Tips and cash tips are entered day by day, like hours — so the grid holds a
  # button, not a text box with a "worksheet" link tucked underneath it.
  it "puts tips behind a button instead of a box beside a worksheet link" do
    get manage_staffing_pay_path

    expect(response.body).to include("Add tips").and include("Add cash tips")
    expect(response.body).to include(%(id="pay-tips-#{member.id}" type="hidden"))
    expect(response.body).to include(%(id="pay-cashtips-#{member.id}" type="hidden"))
    expect(response.body).not_to include(">worksheet<")
  end

  describe "role-aware pricing (rates belong to the work, not the person)" do
    let(:bartender) { create(:house_role, organization: org, name: "Bartender") }
    let(:house_mgr) { create(:house_role, organization: org, name: "House Manager") }

    before do
      create(:staff_role_qualification, organization_staff_member: member, house_role: bartender, hourly_rate_cents: 1300)
      create(:staff_role_qualification, organization_staff_member: member, house_role: house_mgr, hourly_rate_cents: 2500)
    end

    it "pays included entries at their own role's rate plus ad-hoc hours at the chosen role's rate" do
      entry = create(:staff_time_entry, organization: org, person: person, house_role: bartender,
                     approved_at: Time.current, approved_by: owner,
                     started_at: Time.current.change(hour: 18), ended_at: Time.current.change(hour: 21)) # 3h

      post manage_create_staffing_pay_path, params: {
        payday: Date.current.to_s,
        lines: { member.id.to_s => { hours: "2", house_role_id: house_mgr.id.to_s, time_entry_ids: [ entry.id.to_s ] } }
      }

      batch = PayoutBatch.last
      # 3h × $13 (entry, as Bartender) + 2h × $25 (ad-hoc, as House Manager) = $89
      expect(batch.total_cents).to eq(3900 + 5000)
      expect(entry.reload.payout_batch_id).to eq(batch.id) # entry tied so it can't be paid twice
    end

    it "pays multiple ad-hoc lines, each at its own role's rate" do
      post manage_create_staffing_pay_path, params: {
        payday: Date.current.to_s,
        lines: { member.id.to_s => { adhoc: [ "3|#{bartender.id}", "2|#{house_mgr.id}" ] } }
      }

      # 3h × $13 (Bartender) + 2h × $25 (House Manager) = $89
      expect(PayoutBatch.last.total_cents).to eq(3900 + 5000)
    end

    it "ignores a forged role id from another organization" do
      foreign_role = create(:house_role, name: "Other Org Role", default_hourly_rate_cents: 99_900)

      post manage_create_staffing_pay_path, params: {
        payday: Date.current.to_s,
        lines: { member.id.to_s => { hours: "2", house_role_id: foreign_role.id.to_s } }
      }

      # Falls back to the member default rate ($20/hr), not the foreign role.
      expect(PayoutBatch.last.total_cents).to eq(4000)
    end
  end

  describe "draft autosave" do
    # PayDraft uses Rails.cache (null-store in tests) — give it a real store.
    let(:cache) { ActiveSupport::Cache::MemoryStore.new }
    before { allow(Rails).to receive(:cache).and_return(cache) }

    it "saves and restores the draft, and clears it after a paid run" do
      patch manage_staffing_pay_draft_path, params: { draft: '{"payday":"2026-08-01"}' }, as: :json
      expect(response).to have_http_status(:no_content)
      expect(PayDraft.read(org)).to eq('{"payday":"2026-08-01"}')

      post manage_create_staffing_pay_path, params: { lines: { member.id.to_s => { hours: "4" } } }

      expect(PayDraft.read(org)).to be_nil
    end

    # The page saves 0.8 seconds after the last change. That save could land
    # after the run was added and the draft cleared, and put everything just
    # paid back in the draft (Tim, 2026-11-28: Stars & Garters' draft held
    # three days of tips already on the run being funded).
    it "drops a save from a page drawn before the draft was cleared" do
      drawn = Time.current.to_f
      post manage_create_staffing_pay_path, params: { lines: { member.id.to_s => { hours: "4" } } }
      expect(PayDraft.read(org)).to be_nil

      patch manage_staffing_pay_draft_path, params: { draft: '{"lines":{"1":{"bonus":"50.00"}}}', rendered: drawn.to_s }, as: :json
      expect(response).to have_http_status(:no_content)
      expect(PayDraft.read(org)).to be_nil

      # A page drawn since saves as always.
      patch manage_staffing_pay_draft_path, params: { draft: '{"lines":{"1":{"bonus":"50.00"}}}', rendered: (Time.current.to_f + 1).to_s }, as: :json
      expect(PayDraft.read(org)).to eq('{"lines":{"1":{"bonus":"50.00"}}}')
    end

    it "wires the page to stop saving once the form is on its way" do
      get manage_staffing_pay_path
      expect(CGI.unescapeHTML(response.body)).to include("turbo:submit-start->pay-draft#stop", "data-pay-draft-rendered-value=")
    end

    describe "tips pulled from Settle up" do
      let(:day) { SettlementDay.create!(organization: org, date: Date.current - 3, status: "settled", settled_at: Time.current) }
      let(:tips) { day.tip_shares.create!(person: person, amount_cents: 2_622, method: "payout", source: "computed") }
      let(:line) { { tips: "26.22", tips_sheet: [ "#{tips.day_label}|26.22" ], tip_share_ids: [ tips.id ] } }

      it "keeps each day on the run as a real date, even from a draft that held it as text" do
        post manage_create_staffing_pay_path, params: { payday: Date.current.iso8601, lines: { member.id.to_s => line } }

        expect(tips.reload.payout_contribution).to have_attributes(label: "Tips", amount_cents: 2_622,
                                                                   worksheet: [ { "date" => day.date.iso8601, "amount_cents" => 2_622 } ])
      end

      it "restores a draft with each day a real date, so the worksheet's date box shows it" do
        PayDraft.write(org, JSON.generate("lines" => { member.id.to_s => line.stringify_keys.merge("tip_share_ids" => [ tips.id.to_s ]) }))

        get manage_staffing_pay_path

        expect(CGI.unescapeHTML(response.body)).to include(%("tips_sheet":["#{day.date.iso8601}|26.22"]))
        expect(CGI.unescapeHTML(response.body)).not_to include("#{tips.day_label}|26.22")
      end

      it "never adds a day that is already on a run a second time" do
        post manage_create_staffing_pay_path, params: { payday: Date.current.iso8601, lines: { member.id.to_s => line } }
        run = PayoutBatch.current_open_draft(org)
        expect(run.total_cents).to eq(2_622)

        # The same line again, as a stale draft or an old open page holds it, beside a bonus.
        PayDraft.write(org, JSON.generate("lines" => { member.id.to_s => { "tips" => "26.22", "tips_sheet" => [ "#{tips.day_label}|26.22" ], "tip_share_ids" => [ tips.id.to_s ] } }))
        get manage_staffing_pay_path
        expect(CGI.unescapeHTML(response.body)).to include(%("tips":"","tips_sheet":[],"tip_share_ids":[]))

        post manage_create_staffing_pay_path, params: { payday: Date.current.iso8601, lines: { member.id.to_s => line.merge(bonus: "10.00") } }

        expect(run.reload.total_cents).to eq(2_622 + 1_000)
        expect(run.payout_contributions.where(label: "Tips").pluck(:amount_cents)).to eq([ 2_622 ])
        expect(flash[:notice]).to include("Tips for #{tips.day_label} were left off: they are already on a payout run, or that day is open again in Settle up.")
      end

      it "says so when the tips already on a run were all the line had" do
        post manage_create_staffing_pay_path, params: { payday: Date.current.iso8601, lines: { member.id.to_s => line } }

        post manage_create_staffing_pay_path, params: { payday: Date.current.iso8601, lines: { member.id.to_s => line } }

        expect(response).to redirect_to(manage_staffing_pay_path)
        expect(flash[:alert]).to include("Enter hours or an amount for at least one person.", "Tips for #{tips.day_label} were left off")
        expect(PayoutBatch.current_open_draft(org).total_cents).to eq(2_622)
      end
    end

    # A tips number read off the bar's POS exists nowhere else — discarding the
    # draft run must put everything hand-entered back into the shared draft.
    it "rebuilds the shared draft from a discarded staff run" do
      bartender = create(:house_role, organization: org, name: "Bartender")
      create(:staff_role_qualification, organization_staff_member: member, house_role: bartender, hourly_rate_cents: 1300)
      entry = create(:staff_time_entry, organization: org, person: person, house_role: bartender,
                     approved_at: Time.current, approved_by: owner,
                     started_at: Time.current.change(hour: 18), ended_at: Time.current.change(hour: 21))

      post manage_create_staffing_pay_path, params: {
        payday: Date.current.to_s,
        lines: { member.id.to_s => {
          adhoc: [ "2|#{bartender.id}" ],
          time_entry_ids: [ entry.id.to_s ],
          bonus: "10", reimbursement: "5.50", tips: "25", cash_tips: "15",
          tips_sheet: [ "2026-07-18|25" ], cash_tips_sheet: [ "2026-07-19|15" ]
        } }
      }
      batch = PayoutBatch.last
      expect(PayDraft.read(org)).to be_nil # cleared on submit

      delete manage_payout_batch_path(batch)

      draft = JSON.parse(PayDraft.read(org))
      line = draft["lines"][member.id.to_s]
      expect(line["tips"]).to eq("25.00")
      expect(line["tips_sheet"]).to eq([ "2026-07-18|25.00" ])
      expect(line["cash_tips"]).to eq("15.00")
      expect(line["cash_tips_sheet"]).to eq([ "2026-07-19|15.00" ])
      expect(line["bonus"]).to eq("10.00")
      expect(line["reimbursement"]).to eq("5.50")
      expect(line["adhoc"]).to eq([ "2.0|#{bartender.id}" ])
      expect(line["time_entry_ids"]).to eq([ entry.id.to_s ])
      # The entry itself is back in the approved-unpaid pool.
      expect(entry.reload.payout_batch_id).to be_nil
      expect(entry.paid_at).to be_nil
    end
  end

  it "renders the pay grid" do
    get manage_staffing_pay_path
    expect(response).to have_http_status(:ok)
    expect(response.body).to include("Ready Rae").and include("Pay People")
  end

  it "wires the pay date to the live deposit estimate and blocks past dates in the picker" do
    get manage_staffing_pay_path
    expect(response.body).to include("deposit-estimate")            # live "when will they get it" estimate
    expect(response.body).to include(%(min="#{Date.current}"))      # picker floor: today
  end

  it "rejects a pay date in the past" do
    expect {
      post manage_create_staffing_pay_path, params: {
        payday: 2.days.ago.to_date.to_s,
        lines: { member.id.to_s => { hours: "4" } }
      }
    }.not_to change(PayoutBatch, :count)

    expect(response).to redirect_to(manage_staffing_pay_path)
    expect(flash[:alert]).to include("pick today or a later date")
  end

  it "adds the entered hours to the open staffing run (accumulate, not paid yet)" do
    expect {
      post manage_create_staffing_pay_path, params: {
        payday: Date.current.to_s,
        lines: { member.id.to_s => { hours: "4", bonus: "10" } }
      }
    }.to change(PayoutBatch, :count).by(1)

    batch = PayoutBatch.last
    expect(batch.kind).to eq("payout")
    expect(batch.open?).to be(true) # still a draft — funded later from the runs page
    expect(batch.total_cents).to eq(9000) # 4 * $20 + $10 bonus
    expect(org.payout_balance_cents_for(person)).to eq(9000) # earned, awaiting payout
    expect(response).to redirect_to(manage_payout_batch_path(batch))
  end

  it "funds and pays the open staffing run through Connect from the runs page" do
    post manage_create_staffing_pay_path, params: { lines: { member.id.to_s => { hours: "4" } } }
    batch = PayoutBatch.last

    allow(Stripe::PaymentIntent).to receive(:create).and_return(double("pi", id: "pi_1", status: "succeeded", amount: 5000))
    allow(Stripe::Transfer).to receive(:create).and_return(double("tr", id: "tr_1"))

    post_and_pay manage_fund_payout_batch_path(batch)

    expect(batch.reload.status).to eq("completed")
    expect(org.payout_balance_cents_for(person)).to eq(0) # earned then paid
  end

  it "won't start a run when nobody has hours entered" do
    expect {
      post manage_create_staffing_pay_path, params: { lines: { member.id.to_s => { hours: "0" } } }
    }.not_to change(PayoutBatch, :count)
    expect(response).to redirect_to(manage_staffing_pay_path)
  end
end
