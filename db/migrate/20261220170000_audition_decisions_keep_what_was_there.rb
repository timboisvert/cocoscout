# frozen_string_literal: true

# A decision remembers which of its pools and parts the person already had
# before it (1.5.3 review, 2026-12-20): taking a decision back, or changing
# it, takes away only what the decision itself added. Someone already in
# Company, or already cast on a date, stays there. Rows made before this
# are counted as added by their decision, as they were treated until now.
#
# Each pool and part also keeps when its own news was sent, so a Notify
# sent without the cast line leaves the cast news still to send. Rows of a
# decision already notified are marked sent then. Runs no app code.
class AuditionDecisionsKeepWhatWasThere < ActiveRecord::Migration[8.1]
  def up
    %i[audition_decision_pools audition_decision_casts].each do |table|
      add_column table, :already, :boolean, null: false, default: false
      add_column table, :notified_at, :datetime
      execute <<~SQL
        UPDATE #{table} t SET notified_at = d.notified_at
        FROM audition_decisions d WHERE d.id = t.audition_decision_id AND d.notified_at IS NOT NULL
      SQL
    end
  end

  def down
    %i[audition_decision_pools audition_decision_casts].each do |table|
      remove_column table, :already
      remove_column table, :notified_at
    end
  end
end
