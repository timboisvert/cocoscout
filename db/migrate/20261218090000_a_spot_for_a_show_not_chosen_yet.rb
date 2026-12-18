# A spot in a date's order can be kept for a show before anyone knows which
# show it is: a contracted show, or one of a production's (Tim, 2026-12-18).
class ASpotForAShowNotChosenYet < ActiveRecord::Migration[8.1]
  def change
    add_column :roles, :show_spot, :string
  end
end
