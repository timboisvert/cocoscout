# frozen_string_literal: true

# What a spending category is for, on a nonprofit's statement of functional
# expenses (1.6): the share of it that is Program, Management and general,
# and Fundraising, in whole percents that add up to 100. Empty until the
# organization sets it; until then a category has its usual function
# (FunctionalExpenses::USUAL).
class SpendingCategoriesHaveAFunction < ActiveRecord::Migration[8.1]
  def change
    add_column :ledger_accounts, :program_percent, :integer
    add_column :ledger_accounts, :management_percent, :integer
    add_column :ledger_accounts, :fundraising_percent, :integer
  end
end
