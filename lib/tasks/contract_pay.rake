# frozen_string_literal: true

namespace :contract_pay do
  # Contract pay goes to the contractor's organization (Tim, 2026-12-08:
  # "All not yet sent"). A contract payment chooses its payee when it joins
  # a payout run (ContractConnections.pay_target), so one that joined a run
  # before the rule changed still names the contractor's bank account. This
  # takes each such payment out of its unsent run and puts it back in, so it
  # names where it goes now. Runs that have been sent are left as they are.
  # Taking a payment out also brings its amount up to date with ticket
  # sales, as "Update" on the run does.
  desc "Re-point contract payments on unsent payout runs at where they go now. Dry run by default; pass [apply] to do it."
  task :move_unsent, [ :mode ] => :environment do |_t, args|
    apply = args[:mode] == "apply"
    puts apply ? "APPLYING. Nobody is notified." : "DRY RUN: nothing will be written. Re-run as contract_pay:move_unsent[apply] to do it."
    puts

    name_of = ->(payee) { payee.is_a?(Organization) ? "#{payee.name}'s CocoScout balance" : "#{payee&.name || 'nobody'}'s bank account" }
    moved = 0
    failed = 0
    contributions = PayoutContribution.where(source_type: "ContractPayment").where("payout_contributions.amount_cents > 0")
                                      .joins(:payout_batch).merge(PayoutBatch.open_runs)
                                      .preload(:payee, :payout_batch, :source)
    contributions.find_each do |contribution|
      payment = contribution.source
      contract = payment&.contract
      next unless contract&.contractor

      now = ContractConnections.pay_target(contract) || contract.contractor.person
      next if now.nil? || now == contribution.payee

      amount = ActiveSupport::NumberHelper.number_to_currency(contribution.amount_cents / 100.0)
      puts "#{contract.organization.name} run #{contribution.payout_batch_id}: #{amount} to #{contract.contractor.name} (contract #{contract.id}, payment #{payment.id})"
      puts "  from #{name_of.call(contribution.payee)} to #{name_of.call(now)}"
      next (moved += 1) unless apply

      result = ContractorPayoutRunService.refresh_contract_payment!(payment)
      if result.error
        failed += 1
        puts "  NOT MOVED: #{result.error}"
      else
        moved += 1
        after = payment.reload.payout_contribution
        puts "  moved#{" (now #{ActiveSupport::NumberHelper.number_to_currency(after.amount_cents / 100.0)}, brought up to date with ticket sales)" if after && after.amount_cents != contribution.amount_cents}"
      end
    end

    puts
    puts "#{apply ? 'Moved' : 'Would move'}: #{moved}#{"; not moved: #{failed}" if failed.positive?}"
  end
end
