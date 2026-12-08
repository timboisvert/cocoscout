# frozen_string_literal: true

# The words of the notifications around a contract's mailing list
# (ContractMailingLists; Tim, 2026-12-06). Rendering a missing key raises,
# so they are seeded here.
class SeedContractMailingListTemplates < ActiveRecord::Migration[8.1]
  KEYS = %w[mailing_list_offered mailing_list_first_follower mailing_list_milestone mailing_list_words_changed
            mailing_list_contractor_off mailing_list_contractor_on mailing_list_seller_off mailing_list_seller_on].freeze

  def up
    FollowerTemplates.ensure!(keys: KEYS)
  end

  def down
    ContentTemplate.where(key: KEYS).delete_all
  end
end
