# frozen_string_literal: true

# Sales (Superadmin, Sales): who sells CocoScout, what each has earned, the
# organizations they write to, and the emails. Plan:
# ~/.claude/plans/cocoscout-sales-program.md
class CreateSales < ActiveRecord::Migration[8.1]
  def change
    # ---- reps and commission ----
    create_table :sales_reps do |t|
      t.references :user, foreign_key: { on_delete: :nullify }, index: { unique: true }
      t.string :name, null: false
      t.integer :first_year_percent, null: false, default: 20
      t.integer :later_percent, null: false, default: 10
      t.date :ended_on
      # The inbox their sales emails go out from (SalesInbox).
      t.string :inbox_email
      t.text :inbox_credentials
      t.string :inbox_status, null: false, default: "none"
      t.string :inbox_error
      t.datetime :inbox_connected_at
      t.datetime :inbox_checked_at
      t.timestamps
    end

    create_table :lead_imports do |t|
      t.string :filename, null: false
      # Where the list came from, kept on every lead.
      t.string :source
      t.string :status, null: false, default: "columns"
      t.jsonb :headers, null: false, default: []
      t.jsonb :rows, null: false, default: []
      t.jsonb :columns, null: false, default: {}
      # What someone chose for a row that needed a look: { "12" => "blank" }.
      t.jsonb :answers, null: false, default: {}
      t.integer :added_count, null: false, default: 0
      t.integer :updated_count, null: false, default: 0
      t.references :created_by, foreign_key: { to_table: :users, on_delete: :nullify }
      t.datetime :added_at
      t.timestamps
    end

    create_table :sales_programs do |t|
      t.string :key, null: false, index: { unique: true }
      t.string :name, null: false
      t.integer :position, null: false, default: 0
      # The first day anyone in it is written to; nil holds the group.
      t.date :starts_on
      t.datetime :paused_at
      t.timestamps
    end

    create_table :leads do |t|
      t.string :name, null: false
      t.string :kind
      t.string :city
      t.string :state
      t.string :time_zone
      t.string :website
      t.string :ticketing_site
      t.text :notes
      t.boolean :nonprofit, null: false, default: false
      t.string :stage, null: false, default: "new"
      t.datetime :stage_changed_at
      t.references :sales_program, foreign_key: { on_delete: :nullify }
      t.references :sales_rep, foreign_key: { on_delete: :nullify }
      t.references :lead_import, foreign_key: { on_delete: :nullify }
      t.string :source
      t.string :email_found_at
      # The one sentence a rep writes that is only about them.
      t.text :sentence
      t.datetime :chosen_at
      t.string :next_step
      t.datetime :next_step_at
      # Not now: the month to write again. An automatic answer: emails wait.
      t.date :write_again_on
      t.date :emails_wait_until
      # Their own sign-up link, and the offer the emails named.
      t.string :token, null: false, index: { unique: true }
      t.jsonb :offer
      t.datetime :offered_at
      t.datetime :offer_started_at
      t.references :signed_up_user, foreign_key: { to_table: :users, on_delete: :nullify }
      t.references :organization, foreign_key: { on_delete: :nullify }
      t.datetime :signed_up_at
      t.datetime :demo_at
      t.timestamps
      t.index %i[stage sales_rep_id]
    end

    create_table :lead_contacts do |t|
      t.references :lead, null: false, foreign_key: { on_delete: :cascade }
      t.string :name
      t.string :title
      t.string :email
      t.string :phone
      t.boolean :main, null: false, default: false
      t.timestamps
      t.index :email
    end

    create_table :lead_events do |t|
      t.references :lead, null: false, foreign_key: { on_delete: :cascade }
      t.references :user, foreign_key: { on_delete: :nullify }
      t.string :kind, null: false
      t.text :body
      t.datetime :happened_at, null: false
      t.timestamps
      t.index %i[lead_id happened_at]
    end

    # "Is this your lead?": an organization that might be one.
    create_table :lead_matches do |t|
      t.references :lead, null: false, foreign_key: { on_delete: :cascade }
      t.references :organization, null: false, foreign_key: { on_delete: :cascade }
      t.string :reason, null: false
      t.datetime :answered_at
      t.boolean :matched
      t.timestamps
      t.index %i[lead_id organization_id], unique: true
    end

    create_table :sales_assignments do |t|
      t.references :organization, null: false, foreign_key: { on_delete: :cascade }
      t.references :sales_rep, null: false, foreign_key: true
      t.references :lead, foreign_key: { on_delete: :nullify }
      t.date :starts_on, null: false
      # The last day that counts.
      t.date :ends_on
      t.string :note
      t.references :created_by, foreign_key: { to_table: :users, on_delete: :nullify }
      t.timestamps
      t.index :organization_id, unique: true, where: "ends_on IS NULL", name: "index_sales_assignments_one_now"
    end

    create_table :commission_months do |t|
      t.references :sales_rep, null: false, foreign_key: true
      t.date :month, null: false
      t.integer :earned_cents, null: false, default: 0
      t.integer :carried_in_cents, null: false, default: 0
      t.datetime :closed_at, null: false
      t.date :paid_on
      t.string :paid_how
      t.string :paid_note
      t.references :paid_by, foreign_key: { to_table: :users, on_delete: :nullify }
      t.timestamps
      t.index %i[sales_rep_id month], unique: true
    end

    create_table :commission_entries do |t|
      # The rep is still owed it when the organization is deleted.
      t.references :organization, foreign_key: { on_delete: :nullify }
      t.references :sales_rep, null: false, foreign_key: true
      t.string :organization_name, null: false
      t.string :source_type, null: false
      t.bigint :source_id, null: false
      t.string :kind, null: false
      # The month it counts in: its own, or the open one when that has closed.
      t.date :month, null: false
      t.datetime :earned_at, null: false
      t.integer :fee_cents, null: false
      t.integer :percent, null: false
      t.integer :commission_cents, null: false
      t.integer :units, null: false, default: 0
      t.timestamps
      t.index %i[source_type source_id kind month], unique: true, name: "index_commission_entries_one_per_month"
      t.index %i[sales_rep_id month]
    end

    # ---- emails ----
    create_table :sales_emails do |t|
      t.references :lead, null: false, foreign_key: { on_delete: :cascade }
      t.references :sales_rep, foreign_key: { on_delete: :nullify }
      # program, answer, received, automatic, bounce
      t.string :kind, null: false
      t.integer :step
      t.string :status, null: false
      t.string :to_email
      t.string :from_email
      t.string :from_name
      t.string :subject
      t.text :body
      t.date :due_on
      t.string :held_because
      t.datetime :sent_at
      t.references :approved_by, foreign_key: { to_table: :users, on_delete: :nullify }
      t.datetime :approved_at
      t.datetime :answered_at
      t.string :gmail_message_id
      t.string :gmail_thread_id
      t.string :message_id_header
      t.timestamps
      t.index %i[lead_id step], unique: true, where: "kind = 'program'", name: "index_sales_emails_one_per_step"
      t.index :gmail_message_id, unique: true
      t.index :gmail_thread_id
      t.index %i[status due_on]
    end

    # Addresses Sales never writes to again, on any sheet.
    create_table :sales_stops do |t|
      t.string :email, null: false, index: { unique: true }
      t.string :reason, null: false
      t.references :lead, foreign_key: { on_delete: :nullify }
      t.timestamps
    end

    # Older versions of a sales text (a ContentTemplate in "sales").
    create_table :sales_text_versions do |t|
      t.references :content_template, null: false, foreign_key: { on_delete: :cascade }
      t.string :subject
      t.text :body, null: false
      t.references :user, foreign_key: { on_delete: :nullify }
      t.timestamps
    end
  end
end
