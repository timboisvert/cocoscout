# frozen_string_literal: true

# 1.7, Patrons (the plan's §3): one record per person who purchased or gave
# at an organization, matched by email within it. A patron has one or more
# emails, so two records merged by hand keep both addresses; notes from the
# team; and an optional household. Every record that holds a buyer's details
# gains patron_id. Nothing here reads app code: the patrons themselves are
# built by PatronsBackfillJob, one organization at a time.
class CreatePatrons < ActiveRecord::Migration[8.1]
  SOURCES = %i[ticket_orders ticket_memberships ticket_subscriptions ticket_donations ticket_pass_holdings
               ticket_gift_certificates ticket_waitlist_entries ticket_group_bookings course_registrations].freeze

  def change
    create_table :patron_households do |t|
      t.references :organization, null: false, foreign_key: true
      # One year-end letter for the household, addressed to everyone in it.
      t.boolean :one_letter, null: false, default: false
      t.timestamps
    end

    create_table :patrons do |t|
      t.references :organization, null: false, foreign_key: true
      t.references :person, foreign_key: { on_delete: :nullify }
      t.references :patron_household, foreign_key: { on_delete: :nullify }
      t.string :name
      t.string :phone
      # How the patron first came to be: "purchase", "donation", "received".
      t.string :origin, null: false, default: "purchase"
      # The figures for lists (Patrons::Figures), worked out each night and
      # when the patron's page opens; never kept in step sale by sale.
      t.datetime :first_seen_at
      t.datetime :last_visit_at
      t.integer :tickets_count, null: false, default: 0
      t.integer :dates_attended, null: false, default: 0
      t.integer :spent_cents, null: false, default: 0
      t.integer :given_cents, null: false, default: 0
      t.integer :gifts_count, null: false, default: 0
      t.boolean :member, null: false, default: false
      t.boolean :subscriber, null: false, default: false
      t.datetime :figured_at
      t.timestamps
      t.index %i[organization_id last_visit_at]
    end

    create_table :patron_emails do |t|
      t.references :organization, null: false, foreign_key: true
      t.references :patron, null: false, foreign_key: { on_delete: :cascade }
      # Always lowercase.
      t.string :email, null: false
      t.timestamps
      t.index %i[organization_id email], unique: true
    end

    create_table :patron_notes do |t|
      t.references :patron, null: false, foreign_key: { on_delete: :cascade }
      t.references :user, foreign_key: { on_delete: :nullify }
      # Who wrote it, kept in words so the note still says so after the
      # person leaves the team.
      t.string :written_by
      t.text :body, null: false
      t.timestamps
    end

    SOURCES.each do |table|
      add_reference table, :patron, foreign_key: { on_delete: :nullify }, index: true
    end
  end
end
