# frozen_string_literal: true

# The words of the email an organization gets when CocoScout gives a bill
# back (Tim, 2026-12-06). Rendering a missing key raises, so it's seeded here.
class SeedBillRefundedTemplate < ActiveRecord::Migration[8.1]
  KEYS = %w[cocoscout_bill_refunded].freeze

  def up
    PlatformTemplates.ensure!(keys: KEYS)
  end

  def down
    ContentTemplate.where(key: KEYS).delete_all
  end
end
