# frozen_string_literal: true

module Manage
  # Org-facing "Run payout" flow: pay everyone with a connected bank and a
  # positive balance at once through Stripe Connect. Pro-tier (gated by
  # Manage::PaidFeatureGate as a Money feature).
  class PayoutBatchesController < Manage::ManageController
    before_action :ensure_org_owner_or_manager

    def index
      # Catch up any collected contract money that missed its remittance (the
      # org's bank wasn't connected when it arrived). Idempotent and free when
      # there's nothing waiting.
      ContractPaymentCollection.remit_pending!(organization)

      # Active = anything short of fully done: drafts being built, runs funding/
      # paying, partially-paid runs waiting on people, and failed runs needing
      # attention. Completed (and the rare canceled) runs are history below.
      runs = organization.payout_batches.recent.includes(:created_by, items: :payee)
      @active_batches = runs.where.not(status: %w[completed canceled]).to_a
      @completed_batches = runs.where(status: %w[completed canceled]).limit(50).to_a

      # Each listed run's money by payee state — the columns that say WHY a run
      # is partially paid ("$250 waiting on Ned's bank"), not just that it is.
      @run_breakdowns = (@active_batches + @completed_batches).to_h { |b| [ b.id, b.money_by_item_state ] }

      # Where every dollar across ALL runs sits, by what has to happen to it:
      #   ready    — payable now: in a draft (fund the run) or a funded,
      #              partially-paid run (Pay remaining). Something YOU can do.
      #   funding  — ACH clearing on submitted runs; pays out by itself.
      #   waiting  — funded or drafted, but the payee has no bank yet. Nothing
      #              you can do but nudge them.
      #   paid     — all time.
      #   returned — paid and bounced back by the payee's bank (rare).
      # Ready/waiting come from the loaded active runs (there's no cap on those);
      # the rest are sums over every run the org has ever made.
      all_items = PayoutBatchItem.joins(:payout_batch).where(payout_batches: { organization_id: organization.id })
      funding_stage = %w[funding funded processing]
      settling = @active_batches.reject { |b| funding_stage.include?(b.status) }
      sum_state = ->(state, key) { settling.sum { |b| @run_breakdowns[b.id][state][key] } }
      @money_by_state = {
        ready: sum_state.call(:ready, :cents),
        funding: organization.payout_batches.where(status: funding_stage).sum(:total_cents),
        waiting: sum_state.call(:waiting, :cents),
        paid: all_items.where(status: "paid").sum(:amount_cents),
        returned: all_items.where(status: "returned").sum(:amount_cents)
      }
      @counts_by_state = {
        ready: sum_state.call(:ready, :count),
        funding: @active_batches.count { |b| funding_stage.include?(b.status) },
        waiting: sum_state.call(:waiting, :count),
        waiting_runs: settling.count { |b| @run_breakdowns[b.id][:waiting][:count].positive? },
        paid: organization.payout_batches.where(status: "completed").count,
        returned: all_items.where(status: "returned").count
      }
    end

    # Review who would be paid before running anything.
    def new
      load_preview
    end

    # "Add everyone owed": stage every balance not on a run yet onto the one
    # open payout run, then show the run to review. Nothing is funded here —
    # money only moves when the manager funds the run.
    def create
      before_cents = PayoutBatch.current_open_draft(organization)&.total_cents.to_i
      batch = PayoutBatchService.build_for(organization: organization, created_by: Current.user)
      added_cents = batch.reload.total_cents.to_i - before_cents

      if batch.items.empty?
        batch.destroy
        redirect_to manage_new_payout_batch_path, alert: "No one has a connected bank and a balance owed that isn't already on your payout run." and return
      end
      if added_cents <= 0
        redirect_to manage_payout_batch_path(batch), notice: "Everyone owed is already on your payout run." and return
      end

      redirect_to manage_payout_batch_path(batch),
                  notice: "Added #{helpers.number_to_currency(added_cents / 100.0)} to your payout run. Review it, then fund it to pay everyone."
    end

    def show
      @batch = organization.payout_batches.find(params[:id])
      @items = @batch.items.includes(:payee, payout_contributions: :source).order(:created_at).to_a
      # A run that pays from the CocoScout balance first lists its payees in
      # the order it pays them, so a saved Pay order shows here (Tim, 2026-11-22).
      @balance_first = PayoutBatchService.balance_first?(@batch)
      @items = PayoutPayOrder.sort(@batch, @items) if @balance_first

      # A pass is paying this run right now (PayoutRunPaying): the page is
      # each payee being paid, and nothing to press, until it's done.
      return render(:paying) if @batch.paying?

      # The pass just finished, and the progress view sent the manager back
      # here: say what it did, once.
      if params[:finished].present?
        kind, words = finished_flash(@batch)
        return redirect_to(manage_payout_batch_path(@batch), kind => words)
      end

      # Every dollar on the run, by payee state (paid / ready / waiting on bank /
      # returned) — the boxes up top, and the list filter below.
      @breakdown = @batch.money_by_item_state(@items)
      @state_filter = params[:state].to_s.to_sym.presence_in(PayoutBatch::ITEM_STATES)
      @visible_items = @state_filter ? @items.select { |i| PayoutBatch.item_state(i) == @state_filter } : @items

      # What's in the run, by kind of money (staff pay, show payouts, course
      # money, contract payments, advances, balance payouts): the lines' own
      # amounts, and the payees carrying each. Filterable like the states.
      @money_kinds = Hash.new { |h, k| h[k] = { cents: 0, payees: Set.new } }
      @items.each do |item|
        item.payout_contributions.each do |c|
          next if c.excluded_from_payout?

          @money_kinds[c.money_kind][:cents] += c.amount_cents
          @money_kinds[c.money_kind][:payees] << item.id
        end
      end
      @kind_filter = params[:type].to_s.to_sym.presence_in(PayoutContribution::MONEY_KINDS.keys)
      if @kind_filter
        @visible_items = @visible_items.select { |i| i.payout_contributions.any? { |c| c.money_kind == @kind_filter } }
      end

      # Payees who can't be paid yet (no connected bank): in an open run they're
      # a pre-funding warning; in a funded, partially-paid run they're who the
      # run is still waiting on.
      @not_ready_items = if @batch.open? || @batch.status == "partially_paid"
        @items.select { |i| PayoutBatch.item_state(i) == :waiting }
      else
        []
      end
      # Balance first: who the balance pays now, and who waits (the box's
      # words, and the Pay order window).
      @awaiting_balance = @batch.status == "funding" && @batch.funding_status == "awaiting_balance"
      @balance_plan = PayoutBatchService.balance_preview(@batch, @items) if @balance_first && (@batch.open? || @awaiting_balance)
      @covered_ids = @balance_plan ? @balance_plan[:now].to_set(&:id) : Set.new
      @waiting_ids = @balance_plan ? @balance_plan[:later].to_set(&:id) : Set.new
      # Each payee's place in the pay order, numbered on the list. The balance
      # skips a payee it can't cover and goes on to smaller ones, so the two
      # groups' numbers can interleave (3 waits while 4 is covered).
      @pay_rank = @balance_plan ? PayoutPayOrder.sort(@batch, @balance_plan[:now] + @balance_plan[:later]).each_with_index.to_h { |item, i| [ item.id, i + 1 ] } : {}
      # Unpaid items whose payee has since become payable (connected a bank, or
      # a failed transfer worth retrying) — what "Pay remaining" would send.
      @payable_remaining_items = if @batch.status == "partially_paid" && (@batch.funding_status == "succeeded" || @batch.skips_funding?)
        @items.select { |i| PayoutBatch.item_state(i) == :ready }
      else
        []
      end
    end

    # The payees of a run that's being paid, each with where they stand. The
    # run's page reloads this every two seconds until the pass is done
    # (progress_frame_controller), then goes back to the run.
    def progress
      batch = organization.payout_batches.find(params[:id])
      items = batch.items.includes(:payee, :payout_contributions).order(:created_at).to_a
      items = PayoutPayOrder.sort(batch, items) if PayoutBatchService.balance_first?(batch)
      render partial: "manage/payout_batches/paying_progress", locals: { batch: batch, items: items }
    end

    # DEV ONLY: pretend Stripe's payment_intent.succeeded webhook arrived, so a
    # run stuck in "funding" can advance without the Stripe CLI forwarding
    # webhooks. A simulated webhook means no real money reached the test-mode
    # platform balance, so transfers would fail with "insufficient available
    # funds" — first top up the test balance with Stripe's bypass-pending test
    # token (its charges land straight in available balance). Also handles a
    # partially_paid run whose transfers already failed that way: top up and
    # retry. Production settles via the real webhook (stripe_webhooks#create).
    def simulate_funding
      raise ActionController::RoutingError, "Not Found" unless Rails.env.development?

      batch = organization.payout_batches.find(params[:id])
      case batch.status
      when "funding"
        dev_top_up_test_balance!(batch.total_cents)
        PayoutBatchService.advance_funding!(batch, "succeeded")
        redirect_to manage_payout_batch_path(batch), notice: "Simulated: test balance topped up, funding cleared, transfers attempted."
      when "partially_paid", "processing" # processing = crashed mid-process; retry is safe (paid items are skipped)
        remaining = batch.items.where.not(status: "paid").sum(:amount_cents)
        dev_top_up_test_balance!(remaining)
        PayoutBatchService.pay_remaining!(batch)
        redirect_to manage_payout_batch_path(batch), notice: "Simulated: test balance topped up, remaining transfers attempted."
      else
        redirect_to manage_payout_batch_path(batch), alert: "This run isn't waiting on funding."
      end
    rescue Stripe::StripeError, PayoutBatchService::Error => e
      redirect_to manage_payout_batch_path(batch), alert: "Simulation failed: #{e.message}"
    end

    # Send transfers to whoever in an already-funded, partially-paid run has
    # become payable since the last pass. No new funding — the original ACH
    # debit covered the whole run.
    #
    # The transfers go out in a job (PayoutRunPaying), one payee after
    # another, and the run's page shows each as it's paid. A press while a
    # pass is already paying this run does nothing.
    def pay_remaining
      batch = organization.payout_batches.find(params[:id])
      return redirect_to(manage_payout_batch_path(batch), status: :see_other) if batch.paying?

      if (problem = PayoutBatchService.pay_remaining_problem(batch))
        redirect_to(manage_payout_batch_path(batch), alert: problem) and return
      end

      start_paying(batch, "pay_remaining")
    end

    # Fund and pay an existing open run (e.g. a performer run built via
    # "add to payout run"). ACH-debits the org for whatever held money (course
    # sales, collected contract payments) doesn't cover, then transfers to each
    # payee — a fully-held run debits nothing and pays immediately.
    #
    # None of that happens in this request (Tim, 2026-12-14: a run with 20 or
    # more payees outlived the proxy's wait and got a 504 while the payments
    # carried on). The run is claimed for a job (PayoutRunPaying) and its
    # page shows each payee being paid. A second press of Pay now, or a
    # second tab, finds the run already being paid and does nothing.
    def fund
      batch = organization.payout_batches.find(params[:id])
      return redirect_to(manage_payout_batch_path(batch), status: :see_other) if batch.paying?

      unless batch.open? && batch.items.pending.any?
        redirect_to(manage_payout_batch_path(batch), alert: "There's nothing to pay in this run.") and return
      end
      # A fund-free run pays from money already held — ACH-debiting the org to
      # pay itself would charge them twice. pay_now is that run's button.
      if batch.skips_funding?
        redirect_to(manage_payout_batch_path(batch), alert: "This run pays from money CocoScout already holds — use Pay now.") and return
      end

      start_paying(batch, "fund")
    end

    # A run paying from the balance: the bank pays everyone left, now. In a
    # job, like Pay now.
    def pay_rest
      batch = organization.payout_batches.find(params[:id])
      return redirect_to(manage_payout_batch_path(batch), status: :see_other) if batch.paying?

      unless batch.status == "funding" && batch.funding_status == "awaiting_balance"
        redirect_to(manage_payout_batch_path(batch), alert: "This run isn't waiting on your balance.") and return
      end

      start_paying(batch, "pay_rest")
    end

    # A run paying from the balance: move the day the bank pays the rest,
    # when the forecast shows waiting longer would save the debit. Any day
    # from tomorrow to two weeks out; the bank pays on that day's morning.
    def update_bank_day
      batch = organization.payout_batches.find(params[:id])
      unless batch.awaiting_balance?
        redirect_to(manage_payout_batch_path(batch), alert: "This run isn't waiting on your balance.") and return
      end

      zone = ActiveSupport::TimeZone[organization.time_zone] || Time.zone
      today = Time.current.in_time_zone(zone).to_date
      day = Date.iso8601(params[:date].to_s)
      unless day > today && day <= today + 14
        redirect_to(manage_payout_batch_path(batch), alert: "Choose a day from tomorrow to two weeks from now.") and return
      end

      batch.update!(bank_due_at: day.in_time_zone(zone))
      redirect_to manage_payout_batch_path(batch), notice: "Your bank pays whoever is left on #{day.strftime('%A, %B %-d')}."
    rescue Date::Error
      redirect_to manage_payout_batch_path(batch), alert: "Choose a day from tomorrow to two weeks from now."
    end

    # The run's own pay order (PayoutPayOrder), from its Pay order window:
    # the groups in order, and the people in order within them. reset: back
    # to the organization's default.
    def update_pay_order
      batch = organization.payout_batches.find(params[:id])
      unless batch.open? || (batch.status == "funding" && batch.funding_status == "awaiting_balance")
        redirect_to(manage_payout_batch_path(batch), alert: "This run's people are already paid.") and return
      end

      if params[:reset].present?
        batch.update!(pay_order: {})
      else
        keys = batch.items.map { |item| PayoutPayOrder.payee_key(item) }
        batch.update!(pay_order: { "groups" => PayoutPayOrder.clean_groups(params[:groups]),
                                   "payees" => Array(params[:payees]).map(&:to_s) & keys })
      end
      redirect_to manage_payout_batch_path(batch), notice: "Pay order saved."
    end

    # LEGACY: pay a pre-fold course-kind run (skips_funding?) — the money is
    # already in CocoScout's balance, so there's no ACH step. New runs carry
    # held money as held-funds lines on the performer run and go through #fund,
    # which debits nothing when held money covers the run.
    def pay_now
      batch = organization.payout_batches.find(params[:id])
      unless batch.skips_funding?
        redirect_to(manage_payout_batch_path(batch), alert: "This run needs funding first.") and return
      end
      unless batch.items.pending.any?
        redirect_to(manage_payout_batch_path(batch), alert: "There's nothing to pay in this run.") and return
      end
      if Stripe.api_key.blank?
        redirect_to(manage_payout_batch_path(batch), alert: "Payouts aren't configured yet.") and return
      end

      result = CoursePayoutRunExecutor.pay!(batch)
      if result.error.present?
        redirect_to manage_payout_batch_path(batch), alert: result.error
      else
        notice = "Paid #{result.paid} #{'payout'.pluralize(result.paid)} straight to their bank."
        notice += " #{result.failed} couldn't be sent — see below." if result.failed.positive?
        redirect_to manage_payout_batch_path(batch), notice: notice
      end
    end

    # Discard an unfunded draft run: undo everything it staged. Staff hours it
    # pulled in go back to the approved-unpaid pool, and the earning ledger
    # entries it posted are reversed. Only a draft (never-funded) run can be
    # discarded — once funding starts, the money is moving.
    # Close out a run paid except for people with no bank: they move to the
    # standing "Waiting on bank info" run (PayoutRunCloseOut).
    def close_out
      batch = organization.payout_batches.find(params[:id])
      result = PayoutRunCloseOut.close!(batch, by: Current.user)
      names = result.moved.map { |m| m[:payee]&.name }.compact.to_sentence
      redirect_to manage_payout_batch_path(batch),
                  notice: "Closed out. #{names.presence || 'The waiting payees'} moved to the Waiting on bank info run; they're paid the moment they connect a bank."
    rescue PayoutRunCloseOut::Error => e
      redirect_to manage_payout_batch_path(batch), alert: e.message
    end

    # Take one thing back out of a draft run, whatever kind of money it is
    # (PayoutRunRemoval undoes each the way it went in).
    def remove_line
      batch = organization.payout_batches.find(params[:id])
      contribution = batch.payout_contributions.find(params[:contribution_id])
      result = PayoutRunRemoval.remove!(contribution)
      if result.error
        redirect_to manage_payout_batch_path(batch), alert: result.error
      elsif PayoutBatch.exists?(batch.id)
        redirect_to manage_payout_batch_path(batch), notice: result.notice
      else
        redirect_to manage_payout_batches_path, notice: result.notice
      end
    end

    # "Take back" on a run that's waiting on a payee's bank (Tim, 2026-11-30):
    # a show payout, a contract payment, or a person's staff pay comes off the
    # run, and the money the run set aside for it becomes credit toward the
    # next run. They stay owed (PayoutRunRelease).
    def take_back_line
      batch = organization.payout_batches.find(params[:id])
      contribution = batch.payout_contributions.find(params[:contribution_id])
      kind = PayoutRunRelease.take_back_kind(contribution)
      unless kind
        redirect_to manage_payout_batch_path(batch), alert: "Only pay that's still waiting on this run can be taken back." and return
      end

      # A contract payment names the contractor, not the person linked to them.
      payee = (contribution.description.presence if kind == :contract_payment) || contribution.payee&.try(:name) || "The payee"
      what = kind == :staff_pay ? "#{payee}'s staff pay" : contribution.label
      credit_cents = PayoutRunRelease.take_back!(contribution)
      notice = "Took #{what} back from this run."
      notice += " #{helpers.number_to_currency(credit_cents / 100.0)} is now credit toward your next payout run." if credit_cents.positive?
      notice += kind == :staff_pay ? " #{payee}'s hours and amounts are back in Pay People." : " #{payee} is still owed it."
      redirect_to (PayoutBatch.exists?(batch.id) ? manage_payout_batch_path(batch) : manage_payout_batches_path), notice: notice
    rescue PayoutRunRelease::Error => e
      redirect_to manage_payout_batch_path(batch), alert: e.message
    end

    # A contract payment whose ticket sales moved on since it went in: out and
    # back in at the new amount.
    def refresh_line
      batch = organization.payout_batches.find(params[:id])
      contribution = batch.payout_contributions.find(params[:contribution_id])
      payment = contribution.source
      unless contribution.source_type == "ContractPayment" && payment && PayoutRunRemoval.removable?(contribution)
        redirect_to manage_payout_batch_path(batch), alert: "Only a contract payment in a draft run can be updated." and return
      end

      was = payment.amount
      result = ContractorPayoutRunService.refresh_contract_payment!(payment)
      target = result.batch && PayoutBatch.exists?(result.batch.id) ? manage_payout_batch_path(result.batch) : manage_payout_batches_path
      if result.error
        redirect_to target, alert: result.error
      else
        redirect_to target, notice: "Updated #{payment.display_name}: #{helpers.number_to_currency(was)} → #{helpers.number_to_currency(payment.reload.amount)}."
      end
    end

    def destroy
      batch = organization.payout_batches.find(params[:id])
      unless batch.status == "draft"
        redirect_to(manage_payout_batch_path(batch),
                    alert: "Only a draft run that hasn't been funded can be discarded.") and return
      end

      PayoutBatchService.discard!(batch)
      redirect_to manage_payout_batches_path,
                  notice: "Draft run discarded. Any staff hours it held are back in what's waiting to be paid."
    end

    # Dev-only: put test money in the platform's available balance so simulated
    # runs can actually transfer. tok_bypassPending is Stripe's documented test
    # token whose charges skip "pending" and land in available balance.
    def dev_top_up_test_balance!(cents)
      return unless Rails.env.development? && cents.positive?

      Stripe::Charge.create(
        amount: cents, currency: "usd", source: "tok_bypassPending",
        description: "Dev top-up for simulated payout run"
      )
    end

    # Connect the bank/card the org funds payout runs from (Stripe Checkout).
    def connect_funding
      return_to = safe_funding_return_to(params[:return_to])
      success = manage_payout_funding_return_url + "?session_id={CHECKOUT_SESSION_ID}"
      success += "&return_to=#{CGI.escape(return_to)}" if return_to

      url = PayoutFundingService.new(organization).setup_session_url(
        success_url: success,
        cancel_url: return_to ? "#{request.base_url}#{return_to}" : manage_payout_batches_url
      )
      redirect_to url, allow_other_host: true
    rescue PayoutFundingService::Error => e
      redirect_to(return_to || manage_payout_batches_path, alert: "Couldn't start funding setup: #{e.message}")
    end

    def funding_return
      PayoutFundingService.new(organization).save_from_session!(params[:session_id])
      redirect_to(safe_funding_return_to(params[:return_to]) || manage_payout_batches_path,
                  notice: "Funding source connected — you're ready to run payouts.")
    rescue PayoutFundingService::Error => e
      redirect_to(safe_funding_return_to(params[:return_to]) || manage_payout_batches_path,
                  alert: "Couldn't save your funding source: #{e.message}")
    end

    def remove_funding
      PayoutFundingService.new(organization).remove!
      redirect_to(safe_funding_return_to(params[:return_to]) || manage_payout_batches_path,
                  notice: "Funding source removed.")
    end

    private

    # Hand the run to the job that pays it, and show its page, where each
    # payee is seen being paid. When there was nothing to claim (someone else
    # pressed first, or the run moved on), the page says where it stands.
    def start_paying(batch, action)
      PayoutRunPaying.start!(batch, action)
      redirect_to manage_payout_batch_path(batch), status: :see_other
    end

    # What a pass that just finished did, for the run's page: [:notice or
    # :alert, the words]. Whoever wasn't paid comes first, with why.
    def finished_flash(batch)
      failed = batch.items.where(status: "failed").count
      if batch.paying_seen_at.present?
        # Claimed, then silent for ten minutes (PayoutBatch#paying?).
        [ :alert, "Paying this run stopped before it finished. Everyone marked Paid was paid, and nobody is paid twice. You can start it again." ]
      elsif batch.paying_error.present?
        [ :alert, batch.paying_error ]
      elsif failed.positive?
        [ :alert, "#{helpers.pluralize(failed, 'payee')} #{failed == 1 ? "wasn't" : "weren't"} paid. This run lists each one with the reason, and you can try again." ]
      elsif batch.paying_action == "pay_remaining"
        [ :notice, batch.completed? ? "Everyone in this run is paid — run complete." : "Paid everyone who's ready. The rest stay on this run until they connect a bank." ]
      else
        [ :notice, fund_notice(batch) ]
      end
    end

    # What just happened when a run was paid: who the balance paid, and when
    # the rest are paid.
    def fund_notice(batch)
      from_balance = batch.items.where(paid_from_balance: true)
      rest = batch.items.where(status: PayoutBatch::RETRYABLE_ITEM_STATUSES)
      paid_words = "Paid #{helpers.pluralize(from_balance.count, 'payee')} from your CocoScout balance."
      if batch.funding_status == "awaiting_balance"
        due = batch.bank_due_at&.in_time_zone(organization.time_zone)
        "#{from_balance.any? ? "#{paid_words} " : ''}#{from_balance.any? ? "The other #{rest.count}" : 'Everyone'} " \
          "#{rest.count == 1 || from_balance.none? ? 'is' : 'are'} paid as ticket money clears, " \
          "or from your bank on #{due&.strftime('%B %-d') || 'their due date'}."
      elsif batch.funded_at.blank?
        "#{from_balance.any? ? "#{paid_words} " : ''}#{from_balance.any? ? 'The rest are' : 'Everyone in this run is'} paid when your bank debit clears."
      elsif rest.any?
        "Paid everyone with a connected bank. The #{helpers.pluralize(rest.count, 'payee')} without one are paid once they connect."
      else
        "Everyone in this run is paid."
      end
    end

    # Only allow a same-app relative path as the post-funding redirect target,
    # so ?return_to= can't be used as an open redirect.
    def safe_funding_return_to(path)
      path if path.to_s.start_with?("/") && !path.to_s.start_with?("//")
    end

    def organization
      Current.organization
    end

    # Split everyone the org owes into those ready to be paid (connected bank)
    # and those who still need to connect. Used by the review screen.
    CATEGORY_LABELS = { "performer" => "Show payouts", "staffing" => "Staff pay" }.freeze

    # Preview EXACTLY what a New run would create: each payee's balance minus what
    # they already have queued in another open run (same rule build_for uses), so
    # the preview and the actual run agree. Each row carries a breakdown of what
    # the amount is for.
    def load_preview
      committed = PayoutBatchService.committed_by_payee(organization)

      earnings = organization.payout_ledger_entries.where(entry_type: "earning")
                             .group(:payee_type, :payee_id, :category).sum(:amount_cents)
      earnings_by_payee = Hash.new { |h, k| h[k] = [] }
      earnings.each { |(ptype, pid, cat), cents| earnings_by_payee[[ ptype, pid ]] << [ cat, cents ] }

      @ready = []
      @not_ready = []

      organization.payout_balances_by_payee.each do |(payee_type, payee_id), balance|
        next unless PayoutBatchService::PAYABLE_TYPES.include?(payee_type)

        committed_cents = committed[[ payee_type, payee_id ]].to_i
        available = balance - committed_cents
        next unless available.positive?

        payee = payee_type.constantize.find_by(id: payee_id)
        next unless payee

        row = {
          payee: payee,
          cents: available,
          committed_cents: committed_cents,
          lines: preview_breakdown(earnings_by_payee[[ payee_type, payee_id ]], balance, committed_cents)
        }
        if payee.respond_to?(:can_receive_payouts?) && payee.can_receive_payouts?
          @ready << row
        else
          @not_ready << row
        end
      end

      @ready.sort_by! { |r| -r[:cents] }
      @not_ready.sort_by! { |r| -r[:cents] }
      @ready_total_cents = @ready.sum { |r| r[:cents] }
    end

    # A "what for" breakdown that sums to `available` (balance - committed):
    # earnings grouped by category, any advance/payout adjustment, then a
    # deduction for whatever's already queued in another open run.
    def preview_breakdown(category_pairs, balance, committed_cents)
      lines = category_pairs.reject { |_cat, cents| cents.zero? }.map do |cat, cents|
        { label: CATEGORY_LABELS[cat] || cat.to_s.titleize, cents: cents }
      end
      gross = category_pairs.sum { |_cat, cents| cents }
      adjustment = balance - gross
      lines << { label: "Advances / adjustments", cents: adjustment } if adjustment != 0
      lines << { label: "Already queued in an open run", cents: -committed_cents } if committed_cents.positive?
      lines
    end
  end
end
