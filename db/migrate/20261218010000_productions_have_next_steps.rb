# A production made from the new window opens with a Next steps list on its
# page (dates, casting, tickets, pay). Productions that exist already never
# show it.
class ProductionsHaveNextSteps < ActiveRecord::Migration[8.1]
  def change
    add_column :productions, :next_steps, :boolean, default: false, null: false
  end
end
