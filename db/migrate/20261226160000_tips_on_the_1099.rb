# frozen_string_literal: true

# The 2026 Form 1099-NEC shows a person's tips on their own (box 1b) with the
# IRS's code for the occupation they were tipped in (box 1c). The tips stay
# part of the whole amount in box 1a.
class TipsOnThe1099 < ActiveRecord::Migration[8.1]
  def change
    add_column :tax_form_1099s, :tips_cents, :bigint, default: 0, null: false
    add_column :tax_form_1099s, :tip_occupation_codes, :string, array: true, default: [], null: false
  end
end
