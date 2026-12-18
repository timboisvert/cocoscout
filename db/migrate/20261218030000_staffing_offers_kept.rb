# "Keep casting it" on the offer to schedule a role in Staffing: the role
# names an organization chose to keep casting, so the offer is not made again.
class StaffingOffersKept < ActiveRecord::Migration[8.1]
  def change
    add_column :organizations, :staffing_offers_kept, :string, array: true, default: [], null: false
  end
end
