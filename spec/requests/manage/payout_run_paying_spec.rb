# frozen_string_literal: true

require "rails_helper"

# A payout run is paid in a job, not in the request (Tim, 2026-12-14: a run
# with 20 or more payees got a 504 while the payments carried on). Pay now,
# Pay the rest from my bank, and Pay remaining claim the run and answer at
# once; PayoutRunPayJob pays each payee; the run's page shows each one being
# paid; and nobody is paid twice, whatever is pressed or cut off.
RSpec.describe "Paying a payout run in a job", type: :request do
  include ActiveJob::TestHelper

  let(:password) { "Password123!" }
  let(:owner) { create(:user, password: password) }
  let!(:org) do
    create(:organization, :pro, owner: owner, stripe_customer_id: "cus_1", funding_payment_method_id: "pm_1",
                                funding_payment_method_type: "us_bank_account", payout_waits_on_balance: false)
  end
  let!(:owner_role) { create(:organization_role, :manager, user: owner, organization: org) }

  let(:ada) { create(:person, name: "Ada Able", stripe_account_id: "acct_a", payouts_enabled: true) }
  let(:ben) { create(:person, name: "Ben Baker", stripe_account_id: "acct_b", payouts_enabled: true) }
  let(:cal) { create(:person, name: "Cal Clark", stripe_account_id: "acct_c", payouts_enabled: true) }
  let(:ned) { create(:person, name: "Nobank Ned") }

  let!(:batch) do
    b = PayoutBatch.create!(organization: org, kind: "payout", status: "draft", trigger: "manual")
    [ [ ada, 4_000 ], [ ben, 3_000 ], [ cal, 2_000 ], [ ned, 1_000 ] ].each do |payee, cents|
      b.items.create!(payee: payee, amount_cents: cents, status: "pending")
    end
    b.recalculate_total!
    b
  end

  # Every transfer asked of the payment provider: [destination, idempotency key].
  let(:sent) { [] }
  # Destinations the provider refuses, and ones where the job is stopped dead
  # the moment the transfer is asked for.
  let(:refused) { [] }
  let(:cut_off_at) { [] }
  let(:stopped) { Class.new(Exception) } # rubocop:disable Lint/InheritException

  before do
    allow(Stripe::PaymentIntent).to receive(:create).and_return(double("pi", id: "pi_1", status: "succeeded", amount: 10_000))
    allow(Stripe::PaymentIntent).to receive(:retrieve).and_return(double("pi", amount: 10_000, latest_charge: "py_1"))
    allow(Stripe::Transfer).to receive(:create) do |params, opts|
      sent << [ params[:destination], opts[:idempotency_key] ]
      raise stopped if cut_off_at.include?(params[:destination])
      raise Stripe::InvalidRequestError.new("This account can't receive transfers.", "destination") if refused.include?(params[:destination])

      Stripe::Transfer.construct_from(id: "tr_#{sent.size}")
    end
    post handle_signin_path, params: { email_address: owner.email_address, password: password }
  end

  after { clear_enqueued_jobs }

  def status_of(person) = batch.items.find_by(payee: person).status
  def destinations = sent.map(&:first)
  def pay! = perform_enqueued_jobs(only: PayoutRunPayJob)

  describe "Pay now" do
    it "answers at once: the run is claimed and the job queued, and nobody is paid in the request" do
      expect { post manage_fund_payout_batch_path(batch) }.to have_enqueued_job(PayoutRunPayJob).with(batch.id).exactly(:once)

      expect(response).to redirect_to(manage_payout_batch_path(batch))
      expect(sent).to be_empty
      expect(Stripe::PaymentIntent).not_to have_received(:create)
      batch.reload
      expect(batch.status).to eq("draft")
      expect(batch.paying?).to be(true)
      expect(batch.paying_action).to eq("fund")
    end

    it "does nothing on a second press while the run is being paid" do
      post manage_fund_payout_batch_path(batch)
      expect { post manage_fund_payout_batch_path(batch) }.not_to have_enqueued_job(PayoutRunPayJob)
      expect(response).to redirect_to(manage_payout_batch_path(batch))
      expect(flash[:alert]).to be_nil

      pay!
      expect(destinations).to eq(%w[acct_a acct_b acct_c])
    end

    it "pays each payee once in the job, then lets go of the run" do
      post manage_fund_payout_batch_path(batch)
      pay!

      expect(destinations).to eq(%w[acct_a acct_b acct_c])
      expect([ ada, ben, cal ].map { |p| status_of(p) }).to all(eq("paid"))
      expect(status_of(ned)).to eq("pending") # no bank: waits on the run, as always
      batch.reload
      expect(batch.status).to eq("partially_paid")
      expect(batch.paying?).to be(false)
      expect(batch.paying_seen_at).to be_nil
      expect(batch.paying_item_id).to be_nil

      # The queue running the job a second time finds nothing claimed.
      PayoutRunPayJob.perform_now(batch.id)
      expect(sent.size).to eq(3)
    end

    it "notifies the managers and the payees from the job, as it did from the request" do
      post manage_fund_payout_batch_path(batch)
      expect(enqueued_jobs.map { |j| j["job_class"] }).not_to include("PayoutRunSubmittedNotificationJob", "PayoutSentPayeeNotificationJob")

      expect { pay! }.to have_enqueued_job(PayoutRunSubmittedNotificationJob).with(batch.id, funded: true)
                     .and have_enqueued_job(PayoutSentPayeeNotificationJob).with(batch.id)
    end

    it "says what the pass did when the progress view sends the manager back" do
      post manage_fund_payout_batch_path(batch)
      pay!

      get manage_payout_batch_path(batch, finished: 1)
      expect(response).to redirect_to(manage_payout_batch_path(batch))
      expect(flash[:notice]).to eq("Paid everyone with a connected bank. The 1 payee without one are paid once they connect.")
    end

    it "gives the reason when the bank can't be asked, and leaves the run a draft" do
      org.update!(funding_payment_method_id: nil)
      post manage_fund_payout_batch_path(batch)
      pay!

      batch.reload
      expect(batch.status).to eq("draft")
      expect(batch.paying?).to be(false)
      expect(sent).to be_empty
      get manage_payout_batch_path(batch, finished: 1)
      expect(flash[:alert]).to eq("Connect a bank or card to fund payouts first.")
    end

    it "claims nothing once the run has moved on" do
      batch.update!(status: "funding", funding_status: "processing")
      expect { expect(PayoutRunPaying.start!(batch, "fund")).to be(false) }.not_to have_enqueued_job(PayoutRunPayJob)
      expect(batch.reload.paying_seen_at).to be_nil
    end
  end

  describe "the run's page while it's being paid" do
    it "shows each payee waiting, with nothing to press, and reloads itself" do
      post manage_fund_payout_batch_path(batch)
      get manage_payout_batch_path(batch)

      page = Nokogiri::HTML(response.body)
      expect(page.at_css("turbo-frame#payout-run-progress")["src"]).to eq(manage_payout_batch_progress_path(batch))
      expect(page.at_css("[data-controller='progress-frame']")["data-progress-frame-finished-value"]).to eq("false")
      expect(response.body).to include("Paying this run", "0 of 4 payees paid", "nobody is paid twice",
                                       "Ada Able", "Ben Baker", "Cal Clark", "Nobank Ned")
      rows = page.css("[data-payee-state]").to_h { |li| [ li.at_css("span.truncate").text.strip, li["data-payee-state"] ] }
      expect(rows).to eq("Ada Able" => "waiting", "Ben Baker" => "waiting", "Cal Clark" => "waiting", "Nobank Ned" => "skipped")
      expect(response.body).not_to include("confirm-pay-batch", "Discard this draft run")
    end

    it "shows who is paid, who is being paid now, who is waiting, and who wasn't paid, with the reason" do
      items = batch.items.order(:id).to_a
      items[0].update_columns(status: "paid", paid_at: Time.current)
      items[1].update_columns(status: "failed", error: "This account can't receive transfers.")
      batch.update_columns(status: "processing", funding_status: "succeeded", paying_seen_at: Time.current,
                           paying_action: "fund", paying_item_id: items[2].id)

      get manage_payout_batch_progress_path(batch)

      page = Nokogiri::HTML(response.body)
      rows = page.css("[data-payee-state]").to_h { |li| [ li.at_css("span.truncate").text.strip, li["data-payee-state"] ] }
      expect(rows).to eq("Ada Able" => "paid", "Ben Baker" => "not_paid", "Cal Clark" => "now", "Nobank Ned" => "skipped")
      expect(response.body).to include("1 of 4 payees paid · paying Cal Clark", "Paying now", "Not paid",
                                       "This account can&#39;t receive transfers.", "Waiting on bank info")
      # The answer to a reload never names its own address (Turbo would empty the frame).
      expect(page.at_css("turbo-frame#payout-run-progress")["src"]).to be_nil
    end

    it "says it's finished once the pass is done, and where to go" do
      post manage_fund_payout_batch_path(batch)
      pay!

      get manage_payout_batch_progress_path(batch)
      holder = Nokogiri::HTML(response.body).at_css("[data-controller='progress-frame']")
      expect(holder["data-progress-frame-finished-value"]).to eq("true")
      expect(holder["data-progress-frame-done-url-value"]).to eq(manage_payout_batch_path(batch, finished: 1))
      expect(response.body).to include("3 of 4 payees paid")

      # The run's own page is back, with its buttons.
      get manage_payout_batch_path(batch)
      expect(response.body).not_to include("Paying this run")
      expect(response.body).to include("still to pay on this run")
    end

    it "takes a pass with no sign of life for ten minutes as dead: the buttons come back and the run can be paid again" do
      post manage_fund_payout_batch_path(batch)
      clear_enqueued_jobs # the job never ran
      batch.update_columns(paying_seen_at: 11.minutes.ago)

      get manage_payout_batch_path(batch)
      expect(response.body).to include("confirm-pay-batch")
      get manage_payout_batch_path(batch, finished: 1)
      expect(flash[:alert]).to start_with("Paying this run stopped before it finished.")

      expect { post manage_fund_payout_batch_path(batch) }.to have_enqueued_job(PayoutRunPayJob).with(batch.id)
      pay!
      expect(destinations).to eq(%w[acct_a acct_b acct_c])
    end
  end

  describe "a payee who can't be paid" do
    before { refused << "acct_b" }

    it "doesn't stop the others, and the run says plainly who wasn't paid and why" do
      post manage_fund_payout_batch_path(batch)
      pay!

      expect(destinations).to eq(%w[acct_a acct_b acct_c])
      expect(status_of(ada)).to eq("paid")
      expect(status_of(cal)).to eq("paid")
      expect(status_of(ben)).to eq("failed")

      get manage_payout_batch_path(batch, finished: 1)
      expect(flash[:alert]).to eq("1 payee wasn't paid. This run lists each one with the reason, and you can try again.")

      get manage_payout_batch_path(batch)
      panel = Nokogiri::HTML(response.body).at_css("[data-not-paid]")
      expect(panel.text).to include("1 payee wasn't paid", "Ben Baker", "$30.00", "This account can't receive transfers.", "Try again")
      expect(panel.text).not_to include("Ada Able", "Cal Clark")
    end

    it "pays only the unpaid when the manager tries again, in the job" do
      post manage_fund_payout_batch_path(batch)
      pay!
      refused.clear
      sent.clear

      expect { post manage_pay_remaining_payout_batch_path(batch) }.to have_enqueued_job(PayoutRunPayJob).with(batch.id)
      expect(sent).to be_empty
      expect(batch.reload.paying_action).to eq("pay_remaining")
      # A second press while it's going does nothing.
      expect { post manage_pay_remaining_payout_batch_path(batch) }.not_to have_enqueued_job(PayoutRunPayJob)

      pay!
      expect(destinations).to eq(%w[acct_b])
      expect(status_of(ben)).to eq("paid")
      expect(batch.reload.paying?).to be(false)
      get manage_payout_batch_path(batch, finished: 1)
      expect(flash[:notice]).to eq("Paid everyone who's ready. The rest stay on this run until they connect a bank.")
    end
  end

  describe "a pass that is cut off part way" do
    it "keeps its claim when the job is stopped, and the job's next run pays only who is left, with the same key for the payee it was on" do
      post manage_fund_payout_batch_path(batch)
      cut_off_at << "acct_b"
      expect { pay! }.to raise_error(stopped)

      # Ada is paid; the job died asking for Ben's transfer; Cal never came up.
      expect(status_of(ada)).to eq("paid")
      expect(status_of(ben)).to eq("pending")
      batch.reload
      expect(batch.status).to eq("processing")
      expect(batch.paying_seen_at).to be_present
      bens_first_key = sent.last.last

      cut_off_at.clear
      sent.clear
      PayoutRunPayJob.perform_now(batch.id)

      # Ada isn't sent a second transfer. Ben's carries the key it had before,
      # so the provider answers with the first one if that did go through.
      expect(destinations).to eq(%w[acct_b acct_c])
      expect(sent.first.last).to eq(bens_first_key)
      expect([ ada, ben, cal ].map { |p| status_of(p) }).to all(eq("paid"))
      batch.reload
      expect(batch.status).to eq("partially_paid") # Ned still has no bank
      expect(batch.paying_seen_at).to be_nil
      expect(Stripe::PaymentIntent).to have_received(:create).once
    end

    it "lets go of the run and leaves Pay remaining when something breaks inside it" do
      post manage_fund_payout_batch_path(batch)
      allow(PayoutBatchService).to receive(:finalize_status!).and_raise("boom")
      expect { pay! }.to raise_error("boom")

      batch.reload
      expect(batch.paying?).to be(false)
      expect(batch.status).to eq("partially_paid")
      expect(batch.paying_error).to eq(PayoutRunPaying::STOPPED)
      allow(PayoutBatchService).to receive(:finalize_status!).and_call_original

      get manage_payout_batch_path(batch, finished: 1)
      expect(flash[:alert]).to eq(PayoutRunPaying::STOPPED)
      # Nobody is sent a second transfer by the next pass.
      sent.clear
      post manage_pay_remaining_payout_batch_path(batch)
      pay!
      expect(sent).to be_empty
    end
  end

  # Days after a run is submitted its bank debit clears, and the payment
  # provider's webhook says so. Everyone waiting on the debit is paid then,
  # in a job too (spec/requests/stripe_webhooks_spec.rb has the webhook).
  describe "the bank debit clearing" do
    before { batch.update!(status: "funding", funding_status: "processing", funding_payment_intent_id: "pi_1", payday: Date.current) }

    it "marks the run funded and pays each payee once, and running it again pays nobody" do
      claims = []
      allow(PayoutBatchService).to receive(:paying_now!).and_wrap_original do |original, run, item|
        claims << [ run.paying_action, run.paying? ]
        original.call(run, item)
      end

      expect { PayoutRunDebitClearedJob.perform_now(batch.id, 10_000) }
        .to have_enqueued_job(PayoutRunFundedNotificationJob).with(batch.id).exactly(:once)

      expect(destinations).to eq(%w[acct_a acct_b acct_c])
      # While it pays, the run's page shows each payee, as for a manager's pass.
      expect(claims.uniq).to eq([ [ "debit_cleared", true ] ])
      batch.reload
      expect(batch.funded_at).to be_present
      expect(batch.status).to eq("partially_paid") # Ned still has no bank
      expect(batch.paying?).to be(false)
      expect(OrgCashEntry.where(source: batch, entry_type: "funding").sum(:amount_cents)).to eq(10_000)

      # The provider repeats its webhooks.
      expect { PayoutRunDebitClearedJob.perform_now(batch.id, 10_000) }.not_to have_enqueued_job(PayoutRunFundedNotificationJob)
      expect(sent.size).to eq(3)
      expect(OrgCashEntry.where(source: batch, entry_type: "funding").count).to eq(1)
    end

    it "pays only who is left when the job was stopped part way, with the same key for the payee it was on" do
      cut_off_at << "acct_b"
      expect { PayoutRunDebitClearedJob.perform_now(batch.id, 10_000) }.to raise_error(stopped)
      expect(batch.reload.status).to eq("processing")
      expect(status_of(ada)).to eq("paid")
      bens_first_key = sent.last.last

      cut_off_at.clear
      sent.clear
      PayoutRunDebitClearedJob.perform_now(batch.id, 10_000)

      expect(destinations).to eq(%w[acct_b acct_c])
      expect(sent.first.last).to eq(bens_first_key)
      batch.reload
      expect(batch.status).to eq("partially_paid")
      expect(batch.paying_seen_at).to be_nil
    end

    it "waits its turn when a manager's pass has the run, and looks again shortly" do
      batch.update_columns(paying_seen_at: Time.current, paying_action: "pay_rest")

      expect { PayoutRunDebitClearedJob.perform_now(batch.id, 10_000) }
        .to have_enqueued_job(PayoutRunDebitClearedJob).with(batch.id, 10_000, 1)
      expect(sent).to be_empty
      expect(batch.reload.funded_at).to be_nil
    end
  end

  describe "the background passes" do
    it "leave a run alone while a manager's pass is paying it" do
      post manage_fund_payout_batch_path(batch)
      pay!
      ned.update!(stripe_account_id: "acct_n", payouts_enabled: true)
      sent.clear
      post manage_pay_remaining_payout_batch_path(batch) # claimed, the job not yet run

      RetryParkedPayoutsJob.perform_now
      expect(sent).to be_empty

      pay!
      expect(destinations).to eq(%w[acct_n])
      expect(batch.reload.status).to eq("completed")
    end
  end
end
