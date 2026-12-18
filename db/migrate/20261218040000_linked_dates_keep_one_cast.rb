# Linked dates keep one cast: a production's setting, on unless changed, and
# a date's own answer over it (nil uses the production's). Linked dates that
# already differ are set to be cast on their own, so nothing is overwritten
# when this ships. Reads shows, roles, their eligibilities and labels, and
# show_person_role_assignments, all of which exist before it.
class LinkedDatesKeepOneCast < ActiveRecord::Migration[8.1]
  def up
    add_column :productions, :sync_linked_casting, :boolean, default: true, null: false
    add_column :shows, :sync_linked_casting, :boolean

    Show.reset_column_information
    Production.reset_column_information
    Show.where.not(event_linkage_id: nil).where("date_and_time >= ?", Time.current).group_by(&:event_linkage_id).each_value do |dates|
      next if dates.size < 2

      pictures = dates.map { |date| LinkedCastSync.picture(date) }
      next if pictures.uniq.size == 1

      Show.where(id: dates.map(&:id)).update_all(sync_linked_casting: false)
    end
  end

  def down
    remove_column :shows, :sync_linked_casting
    remove_column :productions, :sync_linked_casting
  end
end
