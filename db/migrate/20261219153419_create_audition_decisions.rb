# frozen_string_literal: true

# One decision per person per audition (Tim, 2026-12-19): the talent pools it
# put them in, the dates and parts it cast them in, or Not this time, and
# when they were notified. Pools and casting change when the decision is
# saved; the person hears only from Notify.
#
# Today's decisions (cast_assignment_stages: one row per person per pool,
# cast or rejected, pending or finalized) become these: a person with any
# cast row is chosen, with those pools; otherwise not this time. Notified
# when every row was finalized. A pending cast row was waiting for Finalize
# to add its person to the pool; a saved decision now does that, so its
# membership is made here (30 pending rows in production on 2026-12-19, on
# three open auditions). The stages table stays for the release before this
# one and goes in a later release. Runs no app code.
#
# Decisions that were cleared from the list ("Clear decided" set
# archived_at) are decisions still: the person was told, and My Auditions
# went on showing the result. They come across too, so nobody already
# answered reads as new again.
class CreateAuditionDecisions < ActiveRecord::Migration[8.1]
  def up
    create_table :audition_decisions do |t|
      t.references :audition_cycle, null: false, foreign_key: { on_delete: :cascade }
      t.references :person, null: false, foreign_key: { on_delete: :cascade }
      t.string :outcome, null: false, default: "chosen"
      t.references :decided_by, foreign_key: { to_table: :users, on_delete: :nullify }
      t.datetime :notified_at
      t.timestamps
      t.index %i[audition_cycle_id person_id], unique: true, name: "index_audition_decisions_one_per_person"
    end
    create_table :audition_decision_pools do |t|
      t.references :audition_decision, null: false, foreign_key: { on_delete: :cascade }
      t.references :talent_pool, null: false, foreign_key: { on_delete: :cascade }
      t.timestamps
      t.index %i[audition_decision_id talent_pool_id], unique: true, name: "index_audition_decision_pools_unique"
    end
    create_table :audition_decision_casts do |t|
      t.references :audition_decision, null: false, foreign_key: { on_delete: :cascade }
      t.references :show, null: false, foreign_key: { on_delete: :cascade }
      t.references :role, null: false, foreign_key: { on_delete: :cascade }
      t.timestamps
      t.index %i[audition_decision_id show_id role_id], unique: true, name: "index_audition_decision_casts_unique"
    end

    # decision_type 0 is cast, 1 rejected; status 0 pending, 1 finalized.
    execute <<~SQL
      INSERT INTO audition_decisions (audition_cycle_id, person_id, outcome, notified_at, created_at, updated_at)
      SELECT s.audition_cycle_id, s.assignable_id,
             CASE WHEN bool_or(s.decision_type = 0) THEN 'chosen' ELSE 'not_this_time' END,
             CASE WHEN bool_and(s.status = 1) THEN max(s.updated_at) END,
             min(s.created_at), max(s.updated_at)
      FROM cast_assignment_stages s
      JOIN people p ON p.id = s.assignable_id
      WHERE s.assignable_type = 'Person'
      GROUP BY s.audition_cycle_id, s.assignable_id
    SQL
    execute <<~SQL
      INSERT INTO audition_decision_pools (audition_decision_id, talent_pool_id, created_at, updated_at)
      SELECT DISTINCT d.id, s.talent_pool_id, d.created_at, d.updated_at
      FROM cast_assignment_stages s
      JOIN audition_decisions d ON d.audition_cycle_id = s.audition_cycle_id AND d.person_id = s.assignable_id
      WHERE s.assignable_type = 'Person' AND s.decision_type = 0
    SQL
    execute <<~SQL
      INSERT INTO talent_pool_memberships (talent_pool_id, member_type, member_id, created_at, updated_at)
      SELECT DISTINCT s.talent_pool_id, 'Person', s.assignable_id, now(), now()
      FROM cast_assignment_stages s
      JOIN people p ON p.id = s.assignable_id
      WHERE s.assignable_type = 'Person' AND s.archived_at IS NULL AND s.decision_type = 0 AND s.status = 0
      ON CONFLICT (talent_pool_id, member_type, member_id) DO NOTHING
    SQL
  end

  def down
    drop_table :audition_decision_casts
    drop_table :audition_decision_pools
    drop_table :audition_decisions
  end
end
