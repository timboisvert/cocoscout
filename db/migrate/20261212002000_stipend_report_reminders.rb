# frozen_string_literal: true

# Stipend reports are reminded once, a few days after they're requested or
# sent back and still not sent (Tim, 2026-12-11: where does the person see
# that a report is due). The first notice also says reports are part of it.
class StipendReportReminders < ActiveRecord::Migration[8.1]
  def change
    add_column :stipend_payments, :report_reminded_at, :datetime

    reversible do |dir|
      dir.up do
        StipendTemplates.ensure!(keys: %w[stipend_report_reminder])
        StipendTemplates.ensure!(keys: %w[stipend_started], overwrite: true)
      end
    end
  end
end
