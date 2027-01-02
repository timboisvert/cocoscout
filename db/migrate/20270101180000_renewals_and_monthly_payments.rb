# frozen_string_literal: true

# 1.7, Renewals and monthly payments (the plan's §7): every record the
# piece needs, in one place, so its parts are built against the same
# columns.
class RenewalsAndMonthlyPayments < ActiveRecord::Migration[8.1]
  def change
    # Ticketing settings → Renewals and monthly payments. Each is off until
    # the organization enables it.
    change_table :ticketing_profiles, bulk: true do |t|
      t.boolean :members_renew_on_card, default: false, null: false
      t.boolean :members_pay_monthly, default: false, null: false
      # none, tickets (the organization's ticket tax), or own
      t.string  :membership_tax, default: "none", null: false
      t.string  :membership_tax_name
      t.decimal :membership_tax_percent, precision: 6, scale: 3
      t.boolean :pay_over_time, default: false, null: false
      # any of "2", "4", "monthly"
      t.string  :pay_over_time_choices, array: true, default: [], null: false
      # refund (less card processing) or keep
      t.string  :pay_over_time_unpaid, default: "refund", null: false
    end

    # A level chooses for itself how its members can pay.
    change_table :ticket_membership_levels, bulk: true do |t|
      t.boolean :renews_on_card, default: false, null: false
      t.boolean :pays_monthly, default: false, null: false
    end

    # The organization's own perks, one list for every level.
    create_table :ticket_membership_perks do |t|
      t.references :organization, null: false, foreign_key: true
      t.string :name, null: false
      t.integer :position, default: 0, null: false
      t.timestamps
    end
    create_table :ticket_membership_level_perks do |t|
      t.references :ticket_membership_level, null: false, foreign_key: true
      t.references :ticket_membership_perk, null: false, foreign_key: true
      t.timestamps
      t.index %i[ticket_membership_level_id ticket_membership_perk_id], unique: true, name: "index_level_perks_on_level_and_perk"
    end

    # A season or a multi-show pass chooses for itself too; nil is what the
    # settings page allows.
    add_column :ticket_passes, :pay_over_time_choices, :string, array: true

    # A membership: how it's paid, what was agreed to, and its tax lines.
    change_table :ticket_memberships, bulk: true do |t|
      # full or monthly
      t.string   :pay_mode, default: "full", null: false
      t.integer  :monthly_cents
      t.date     :paid_through
      t.boolean  :renews, default: false, null: false
      t.datetime :renew_stopped_at
      t.jsonb    :tax_lines, default: [], null: false
    end

    # The saved card, on the patron: a customer record with the card
    # processor per patron per organization, made only when the buyer
    # chooses to renew, to pay monthly or over time, or to give monthly.
    change_table :patrons, bulk: true do |t|
      t.string :stripe_customer_id
      t.string :card_payment_method_id
      t.string :card_brand
      t.string :card_last4
    end

    # What a buyer agreed to pay, and each payment of it.
    create_table :ticket_payment_plans do |t|
      t.references :organization, null: false, foreign_key: true
      t.references :patron, foreign_key: true
      # What it pays for: a TicketMembership, a TicketPurchase (a season or
      # a pass), a CourseRegistration; nil for a monthly gift.
      t.references :subject, polymorphic: true
      # membership_renewal, membership_monthly, over_time, course_over_time, donation_monthly
      t.string   :kind, null: false
      # active, paid_off, stopped, ended_unpaid
      t.string   :status, default: "active", null: false
      t.string   :token, null: false
      t.string   :email
      t.string   :name
      # nil for one with no end (monthly, a renewal each term)
      t.integer  :payments_count
      t.integer  :amount_cents, default: 0, null: false
      t.date     :next_due_on
      t.date     :last_due_on
      # refund or keep, for one paid over time
      t.string   :unpaid
      # The words agreed to, when, from where, and the card then.
      t.jsonb    :consent, default: {}, null: false
      t.datetime :stopped_at
      t.bigint   :stopped_by_id
      t.references :donation_campaign, foreign_key: false
      t.timestamps
      t.index :token, unique: true
      t.index %i[status next_due_on]
    end
    create_table :ticket_plan_payments do |t|
      t.references :ticket_payment_plan, null: false, foreign_key: true
      t.references :organization, null: false, foreign_key: true
      t.integer  :position, default: 1, null: false
      t.date     :due_on, null: false
      # due, paid, failed, refunded, canceled
      t.string   :status, default: "due", null: false
      t.integer  :amount_cents, default: 0, null: false
      t.integer  :tax_cents, default: 0, null: false
      t.jsonb    :tax_lines, default: [], null: false
      t.integer  :platform_fee_cents, default: 0, null: false
      t.integer  :processing_cents, default: 0, null: false
      t.integer  :buyer_fee_cents, default: 0, null: false
      t.integer  :total_cents, default: 0, null: false
      t.integer  :org_net_cents, default: 0, null: false
      t.integer  :stripe_fee_cents
      t.string   :stripe_payment_intent_id
      t.string   :stripe_charge_id
      t.datetime :paid_at
      t.integer  :tries, default: 0, null: false
      t.datetime :last_tried_at
      t.string   :failure
      t.integer  :reminders, default: 0, null: false
      # What the payment made: the renewal's new membership, a month's gift.
      t.references :made, polymorphic: true
      t.timestamps
      t.index %i[status due_on]
      t.index :stripe_payment_intent_id
    end
  end
end
