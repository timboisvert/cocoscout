# frozen_string_literal: true

# Newsletters on every plan (its step 3; Tim, 2026-12-06). All additive.
#
#   - a pack of emails can be paid for by card when it is bought (the
#     Producer plan has no monthly bill), keeps its receipt, and can be
#     given back while none of it is used;
#   - an organization keeps the card it bought with, the address replies
#     to its emails go to, and whether CocoScout has paused its sending;
#   - an email can wait for CocoScout to look at it before it sends.
class NewslettersOnEveryPlan < ActiveRecord::Migration[8.1]
  def change
    change_table :follower_email_blocks, bulk: true do |t|
      t.string :paid_by, null: false, default: "bill"
      t.string :stripe_payment_intent_id
      t.string :stripe_refund_id
      t.string :receipt_url
      t.datetime :refunded_at
      t.bigint :refunded_by_id
    end
    add_index :follower_email_blocks, :stripe_payment_intent_id, unique: true, where: "stripe_payment_intent_id IS NOT NULL"
    add_foreign_key :follower_email_blocks, :users, column: :refunded_by_id, on_delete: :nullify

    change_table :organizations, bulk: true do |t|
      t.string :email_card_payment_method_id
      t.string :email_card_brand
      t.string :email_card_last4
      t.string :newsletter_reply_to
      t.datetime :newsletters_paused_at
      t.string :newsletters_paused_reason
    end

    change_table :follower_emails, bulk: true do |t|
      t.datetime :held_at
      t.bigint :held_by_id
      t.integer :held_buy_blocks, null: false, default: 0
      t.datetime :cleared_at
      t.bigint :cleared_by_id
      t.datetime :sent_back_at
      t.text :sent_back_note
    end
    add_foreign_key :follower_emails, :users, column: :cleared_by_id, on_delete: :nullify
    add_foreign_key :follower_emails, :users, column: :held_by_id, on_delete: :nullify
    add_index :follower_emails, :held_at, where: "held_at IS NOT NULL"
  end
end
