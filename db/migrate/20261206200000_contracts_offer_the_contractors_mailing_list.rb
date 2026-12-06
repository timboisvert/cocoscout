# frozen_string_literal: true

# Newsletters, step 1 (Tim, 2026-12-06): a contract whose tickets are sold on
# CocoScout offers its contractor's mailing list at checkout, by itself.
#
#   contracts.offers_mailing_list     the seller's switch, per contract, on to
#                                     start; changed with no amendment
#   mailing_lists.contractor_offers   the contractor's own switch for the list
#                                     an organization keeps for it
#   mailing_lists.words_changed_*     who last changed the box's words, and
#                                     when: either side can
#   mailing_lists.box_notified_at     the contractor's side was notified that
#                                     the box is on (once)
#   mailing_lists.milestone_notified  the largest follower milestone notified
#
# A contractor's list that exists today keeps the words it shows: its default
# was "Send me news about <the list's name>", and the default becomes "Send me
# news from <the contractor>", so the old words are written onto it.
class ContractsOfferTheContractorsMailingList < ActiveRecord::Migration[8.1]
  def up
    add_column :contracts, :offers_mailing_list, :boolean, default: true, null: false
    add_column :mailing_lists, :contractor_offers, :boolean, default: true, null: false
    add_column :mailing_lists, :words_changed_at, :datetime
    add_reference :mailing_lists, :words_changed_by, foreign_key: { to_table: :users }, index: true
    add_reference :mailing_lists, :words_changed_by_organization, foreign_key: { to_table: :organizations }, index: true
    add_column :mailing_lists, :box_notified_at, :datetime
    add_column :mailing_lists, :milestone_notified, :integer, default: 0, null: false

    execute <<~SQL.squish
      UPDATE mailing_lists
         SET checkout_words = 'Send me news about ' || name
       WHERE contractor_id IS NOT NULL AND source_list_id IS NULL AND kind = 'group'
         AND (checkout_words IS NULL OR checkout_words = '')
    SQL
  end

  def down
    remove_column :mailing_lists, :milestone_notified
    remove_column :mailing_lists, :box_notified_at
    remove_reference :mailing_lists, :words_changed_by_organization, foreign_key: { to_table: :organizations }
    remove_reference :mailing_lists, :words_changed_by, foreign_key: { to_table: :users }
    remove_column :mailing_lists, :words_changed_at
    remove_column :mailing_lists, :contractor_offers
    remove_column :contracts, :offers_mailing_list
  end
end
