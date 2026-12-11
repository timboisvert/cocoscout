# frozen_string_literal: true

# Every morning at 7 (Central), before the 8 o'clock pass that pays runs from
# the CocoScout balance: for each organization using stipends, make each
# stipend's payments through the horizon, request the reports whose period
# ends today (or ended unrequested), remind once about those still not
# sent a few days on, and put the payments whose day has come
# on the open payout run. Managers hear what joined the run.
class StipendsDailyJob < ApplicationJob
  queue_as :default

  def perform(on: nil)
    Organization.where(stipends_enabled: true).find_each do |organization|
      run_for(organization, on: on || organization_today(organization))
    rescue StandardError => e
      Rails.logger.error("StipendsDailyJob failed for organization #{organization.id}: #{e.class}: #{e.message}")
      Sentry.capture_exception(e) if defined?(Sentry)
    end
  end

  def self.run_for(organization, on: Date.current)
    new.run_for(organization, on: on)
  end

  def run_for(organization, on:)
    stipends = Stipend.where(organization: organization).running(on).includes(:amount_changes, :person)
    stipends.each { |stipend| stipend.sync_payments!(through: on + Stipend::HORIZON_DAYS) }

    payments = StipendPayment.where(organization: organization, stipend_id: stipends.map(&:id))
                             .includes(:stipend, :person, :payout_contribution).to_a

    stipends.each { |stipend| stipend.request_due_reports!(on) }

    payments.select(&:report_reminder_due?).each do |payment|
      payment.update!(report_reminded_at: Time.current)
      StipendNotices.report_reminder(payment)
    end

    open_id = PayoutBatch.current_open_draft(organization)&.id
    ready = payments.select { |p| p.ready_for_run?(on, open_batch_id: open_id) }
    added = ready.any? ? StipendRun.add!(ready, on: on) : []
    StipendNotices.on_run(added) if added.any?
    if (batch = PayoutBatch.current_open_draft(organization))
      StipendRun.take_overpaid!(organization, batch)
      batch.recalculate_total!
    end
    added
  end

  private

  def organization_today(organization)
    zone = ActiveSupport::TimeZone[organization.time_zone.to_s] || Time.zone
    Time.current.in_time_zone(zone).to_date
  end
end
